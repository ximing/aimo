import AppKit
import Combine
import Foundation
import ServiceManagement

enum AppSection: String, CaseIterable, Identifiable {
    case home
    case review
    case pending
    case trash

    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: "全部笔记"
        case .review: "间隔复习"
        case .pending: "待同步"
        case .trash: "回收站"
        }
    }
    var icon: String {
        switch self {
        case .home: "note.text"
        case .review: "clock.arrow.circlepath"
        case .pending: "arrow.triangle.2.circlepath"
        case .trash: "trash"
        }
    }
}

struct DroppedMediaPayload: Identifiable, Equatable, Sendable {
    let id = UUID()
    let data: Data
    let filename: String
    let mimeType: String
}

struct EditorTarget: Identifiable, Equatable {
    let id = UUID()
    let mode: Mode
    var quotedMemo: Memo?
    var initialText: String = ""
    var initialDroppedFiles: [URL] = []
    var initialDroppedMedia: [DroppedMediaPayload] = []

    enum Mode: Equatable {
        case create
        case edit(Memo)
        case editPending(PendingSyncItem)
    }

    var draftKey: String {
        switch mode {
        case .create: "create"
        case .edit(let memo): "edit:\(memo.memoId)"
        case .editPending(let item): "pending:\(item.id)"
        }
    }
}

/// Decoupled observable state for the right-pane memo detail reader so async backlinks/related
/// fetches never re-render the sidebar or feed list.
@MainActor
final class DetailStore: ObservableObject {
    @Published var memo: Memo?
    @Published var backlinks: [Memo] = []
    @Published var relatedMemos: [Memo] = []
    @Published var isLoading: Bool = false

    func reset() {
        memo = nil
        backlinks = []
        relatedMemos = []
        isLoading = false
    }
}

/// Decoupled observable state for the desktop widget so typing quick notes or cycling cards
/// never triggers SwiftUI re-renders in the main 3-column workspace.
@MainActor
final class WidgetStore: ObservableObject {
    @Published var isAuthenticated: Bool = false
    @Published var snapshot: WidgetSnapshot?
    @Published var cardIndex: Int = 0
    @Published var composeMode: Bool = false
    @Published var draftText: String = ""
    @Published var saving: Bool = false
    @Published var status: String?

    func reset() {
        isAuthenticated = false
        snapshot = nil
        cardIndex = 0
        composeMode = false
        draftText = ""
        saving = false
        status = nil
    }
}

@MainActor
final class AppCoordinator: ObservableObject {
    // MARK: - Preferences Keys
    private enum Prefs {
        static let origin = "aimo.origin"
        static let appearance = "aimo.appearance"
        static let showWidget = "aimo.widget.visible"
        static let showMenuBarIcon = "aimo.menubar.visible"
        static let preferLocalOCR = "aimo.ocr.preferLocal"
    }

    // MARK: - Dependencies
    let transport: URLSession
    let baseStorageDirectory: URL?
    let mediaCache: MediaCache
    let oidcAuthenticator = OIDCAuthenticator()
    let syncEngine = OfflineSyncEngine()
    let toastCenter = ToastCenter()
    let widget = WidgetStore()
    let detail = DetailStore()

    /// Event streams that don't invalidate SwiftUI trees when fired.
    let focusSearchSubject = PassthroughSubject<Void, Never>()
    let incomingCaptureSubject = PassthroughSubject<(String?, [URL], [DroppedMediaPayload]), Never>()

    private let persistPreferences: Bool
    private let useKeychain: Bool
    private var syncCancellable: AnyCancellable?
    private var widgetDraftSaveTask: Task<Void, Never>?
    private var feedTask: Task<Void, Never>?
    private var feedGeneration: Int = 0
    private var detailTask: Task<Void, Never>?

    // MARK: - Session & Environment
    @Published var origin: String {
        didSet {
            if persistPreferences { UserDefaults.standard.set(origin, forKey: Prefs.origin) }
        }
    }
    @Published private(set) var session: StoredSession? {
        didSet {
            widget.isAuthenticated = (session != nil)
            onStatusSummaryChanged?()
        }
    }
    private(set) var accountStore: AccountStore?
    @Published var oidcEnabled: Bool = true
    @Published var oidcAccount: OidcAccount?
    @Published var isAuthenticating: Bool = false
    @Published var authError: String?

    @Published var online: Bool = true {
        didSet { onStatusSummaryChanged?() }
    }
    @Published var asleep: Bool = false
    @Published var windowVisible: Bool = false

    // MARK: - Preferences
    @Published var appearance: AppearanceMode {
        didSet {
            if persistPreferences { UserDefaults.standard.set(appearance.rawValue, forKey: Prefs.appearance) }
            onAppearanceChanged?(appearance)
        }
    }
    @Published var showDesktopWidget: Bool {
        didSet {
            if persistPreferences { UserDefaults.standard.set(showDesktopWidget, forKey: Prefs.showWidget) }
            onWidgetVisibilityChanged?(showDesktopWidget)
            onStatusSummaryChanged?()
            if showDesktopWidget && session != nil {
                Task { await refreshWidgetIfNeeded(force: false) }
            }
        }
    }
    @Published var showMenuBarIcon: Bool {
        didSet {
            if persistPreferences { UserDefaults.standard.set(showMenuBarIcon, forKey: Prefs.showMenuBarIcon) }
            onMenuBarVisibilityChanged?(showMenuBarIcon)
        }
    }
    @Published var preferLocalOCR: Bool {
        didSet {
            if persistPreferences { UserDefaults.standard.set(preferLocalOCR, forKey: Prefs.preferLocalOCR) }
        }
    }

    // MARK: - Navigation & Feed State
    @Published var activeSection: AppSection = .home
    @Published var filter: MemoFilter = MemoFilter()
    @Published var memos: [Memo] = []
    @Published var pagination: Pagination?
    @Published var isLoadingFeed: Bool = false
    @Published var isLoadingMore: Bool = false
    @Published var feedError: String?

    @Published var categories: [Category] = [] {
        didSet {
            categoryNameById = Dictionary(uniqueKeysWithValues: categories.map { ($0.categoryId, $0.name) })
        }
    }
    private(set) var categoryNameById: [String: String] = [:]

    @Published var tags: [Tag] = []
    @Published var activityStats: ActivityStats?
    @Published var onThisDay: OnThisDayResponse? {
        didSet { rebuildInsightCards() }
    }
    @Published var recommendations: [Memo] = [] {
        didSet { rebuildInsightCards() }
    }
    private(set) var insightCards: [WidgetReviewCard] = []

    @Published var selectedMemoId: String?
    @Published var selectedPendingId: String?

    // Multi-select for Composer & Markdown export
    @Published var isSelectingForCompose: Bool = false
    @Published var selectedComposeIds: [String] = []
    @Published var composerSources: [Memo]?

    // Active sheets / modals
    @Published var editorTarget: EditorTarget?
    @Published var previewAttachments: [Attachment] = []
    @Published var previewIndex: Int = 0
    @Published var isPreviewPresented: Bool = false

    // MARK: - Trash State
    @Published var trashMemos: [Memo] = []
    @Published var trashTotal: Int = 0
    @Published var trashPage: Int = 1
    @Published var trashTotalPages: Int = 1
    @Published var isLoadingTrash: Bool = false
    @Published var isLoadingMoreTrash: Bool = false
    @Published var trashError: String?

    // MARK: - Spaced Repetition State
    @Published var reviewCards: [SRCard] = []
    @Published var reviewIndex: Int = 0
    @Published var reviewFlipped: Bool = false
    @Published var reviewTotalDue: Int = 0 {
        didSet { onStatusSummaryChanged?() }
    }
    @Published var reviewDailyLimit: Int = 20
    @Published var reviewLoading: Bool = false
    @Published var reviewSubmitting: Bool = false
    @Published var reviewError: String?
    @Published var srSettings: SRSettings?
    @Published var srTotalCards: Int = 0
    @Published var reviewCompletedCount: Int = 0

    // MARK: - Forwarding Properties (isolated ObservableObjects — zero main-window invalidation)
    var widgetSnapshot: WidgetSnapshot? {
        get { widget.snapshot }
        set { widget.snapshot = newValue }
    }
    var widgetCardIndex: Int {
        get { widget.cardIndex }
        set { widget.cardIndex = newValue }
    }
    var widgetComposeMode: Bool {
        get { widget.composeMode }
        set { widget.composeMode = newValue }
    }
    var widgetDraftText: String {
        get { widget.draftText }
        set { widget.draftText = newValue }
    }
    var widgetSaving: Bool {
        get { widget.saving }
        set { widget.saving = newValue }
    }
    var widgetStatus: String? {
        get { widget.status }
        set { widget.status = newValue }
    }
    var selectedMemoDetail: Memo? {
        get { detail.memo }
        set { detail.memo = newValue }
    }
    var backlinks: [Memo] {
        get { detail.backlinks }
        set { detail.backlinks = newValue }
    }
    var relatedMemos: [Memo] {
        get { detail.relatedMemos }
        set { detail.relatedMemos = newValue }
    }
    var isLoadingDetail: Bool {
        get { detail.isLoading }
        set { detail.isLoading = newValue }
    }
    var toast: ToastItem? {
        get { toastCenter.current }
        set { toastCenter.current = newValue }
    }

    // MARK: - Periodic Bookkeeping
    private var lastPollDate: Date = .distantPast
    private var lastDayCheck: String = AimoDateFormat.dayKey()

    // MARK: - AppDelegate Hooks
    var onOpenMainWindow: ((AppSection, String?) -> Void)?
    var onWidgetVisibilityChanged: ((Bool) -> Void)?
    var onMenuBarVisibilityChanged: ((Bool) -> Void)?
    var onAppearanceChanged: ((AppearanceMode) -> Void)?
    var onOpenSettings: (() -> Void)?
    var onStatusSummaryChanged: (() -> Void)?

    // MARK: - Init

    init(
        transport: URLSession = AimoAPI.defaultSession,
        baseStorageDirectory: URL? = nil,
        persistPreferences: Bool = true,
        useKeychain: Bool? = nil
    ) {
        self.transport = transport
        self.baseStorageDirectory = baseStorageDirectory
        self.persistPreferences = persistPreferences
        self.useKeychain = useKeychain ?? persistPreferences
        self.mediaCache = MediaCache(session: transport)

        if persistPreferences {
            self.origin = UserDefaults.standard.string(forKey: Prefs.origin) ?? AimoProtocol.defaultOrigin
            self.appearance = AppearanceMode(rawValue: UserDefaults.standard.string(forKey: Prefs.appearance) ?? "") ?? .system
            self.showDesktopWidget = UserDefaults.standard.bool(forKey: Prefs.showWidget)
            self.showMenuBarIcon = UserDefaults.standard.object(forKey: Prefs.showMenuBarIcon) as? Bool ?? true
            self.preferLocalOCR = UserDefaults.standard.object(forKey: Prefs.preferLocalOCR) as? Bool ?? true
        } else {
            self.origin = AimoProtocol.defaultOrigin
            self.appearance = .system
            self.showDesktopWidget = false
            self.showMenuBarIcon = false
            self.preferLocalOCR = true
        }
        self.syncCancellable = syncEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
            self?.onStatusSummaryChanged?()
        }
    }

    var isAuthenticated: Bool { session != nil }

    var currentAPI: AimoAPI? {
        guard let session else { return nil }
        return AimoAPI(origin: session.origin, token: session.token, transport: transport)
    }

    var hasUnsavedMainWork: Bool {
        editorTarget != nil || composerSources != nil || syncEngine.isSyncing
    }

    var launchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            showToast(enabled ? "已开启登录时自动启动" : "已关闭登录时自动启动", style: .success)
        } catch {
            showToast("无法更改登录启动设置：\(error.localizedDescription)", style: .warning)
        }
    }

    private func rebuildInsightCards() {
        insightCards = Self.buildWidgetCards(onThisDay: onThisDay, recommendations: recommendations)
    }

    // MARK: - Lifecycle & Bootstrap

    func restoreSessionOnLaunch() {
        guard useKeychain else { return }
        do {
            if let saved = try KeychainStore.readSession() {
                activateSession(saved, persistToKeychain: false)
                Task { await refreshAllAfterAuth() }
            } else {
                Task { await checkOidcStatus() }
            }
        } catch {
            authError = error.localizedDescription
        }
    }

    func activateSession(_ newSession: StoredSession, persistToKeychain: Bool = true) {
        if persistToKeychain && useKeychain {
            do {
                try KeychainStore.saveSession(newSession)
            } catch {
                showToast(error.localizedDescription, style: .error)
            }
        }
        origin = newSession.origin
        session = newSession
        authError = nil

        let store = AccountStore(
            baseDirectory: baseStorageDirectory,
            origin: newSession.origin,
            uid: newSession.user.uid
        )
        accountStore = store

        // Instant cold-start render from per-account local cache
        memos = store.loadRecentMemos()
        let taxonomy = store.loadTaxonomy()
        categories = taxonomy.categories
        tags = taxonomy.tags
        activityStats = store.loadActivityStats()
        widget.snapshot = store.loadWidgetSnapshot()
        widget.draftText = store.loadWidgetDraft()
        widget.cardIndex = 0
        widget.status = nil

        syncEngine.configure(
            store: store,
            apiProvider: { [weak self] in self?.currentAPI },
            onMemoSynced: { [weak self] memo, isCreate in
                self?.handleSyncedMemo(memo, isCreate: isCreate)
            },
            onSessionExpired: { [weak self] in
                self?.handleSessionExpired()
            }
        )
    }

    func checkOidcStatus() async {
        guard let clean = try? AimoProtocol.normalizedOrigin(origin) else { return }
        let api = AimoAPI(origin: clean, token: "", transport: transport)
        if let status = try? await api.oidcStatus() {
            oidcEnabled = status.enabled
        }
    }

    func signInWithOIDC() async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        do {
            let clean = try AimoProtocol.normalizedOrigin(origin)
            let result = try await oidcAuthenticator.signIn(origin: clean, transport: transport)
            let stored = StoredSession(origin: clean, token: result.token, user: result.user)
            activateSession(stored)
            showToast("欢迎回来，\(result.user.displayName)", style: .success)
            await refreshAllAfterAuth()
        } catch let error as AimoError where error == .cancelled {
            return
        } catch {
            authError = error.localizedDescription
        }
    }

    func handleIncomingOidcURL(_ url: URL) {
        guard let code = AimoProtocol.extractOidcCode(from: url) else { return }
        oidcAuthenticator.cancel()
        Task { await redeemOidcManualCode(code) }
    }

    func redeemOidcManualCode(_ rawCode: String) async {
        guard !isAuthenticating else { return }
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        do {
            let result = try await oidcAuthenticator.redeemManualCode(rawCode, transport: transport)
            let clean: String
            if let last = oidcAuthenticator.lastOrigin {
                clean = last
            } else {
                clean = try AimoProtocol.normalizedOrigin(origin)
            }
            let stored = StoredSession(origin: clean, token: result.token, user: result.user)
            activateSession(stored)
            showToast("欢迎回来，\(result.user.displayName)", style: .success)
            await refreshAllAfterAuth()
        } catch {
            authError = error.localizedDescription
        }
    }

    func signInWithPassword(email: String, password: String) async {
        guard !isAuthenticating else { return }
        let cleanEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanEmail.isEmpty, !password.isEmpty else {
            authError = "请输入邮箱和密码。"
            return
        }
        isAuthenticating = true
        authError = nil
        defer { isAuthenticating = false }
        do {
            let clean = try AimoProtocol.normalizedOrigin(origin)
            let api = AimoAPI(origin: clean, token: "", transport: transport)
            let result = try await api.login(email: cleanEmail, password: password)
            let stored = StoredSession(origin: clean, token: result.token, user: result.user)
            activateSession(stored)
            showToast("登录成功", style: .success)
            await refreshAllAfterAuth()
        } catch {
            authError = error.localizedDescription
        }
    }

    func signOut() async {
        if let api = currentAPI {
            await api.logout()
        }
        clearSessionState(message: "已退出登录")
    }

    func handleSessionExpired() {
        clearSessionState(message: "登录已过期，请重新登录")
    }

    private func clearSessionState(message: String?) {
        widgetDraftSaveTask?.cancel()
        feedTask?.cancel()
        detailTask?.cancel()
        InlineAudioPlayer.shared.stop()
        oidcAuthenticator.cancel()
        if useKeychain {
            try? KeychainStore.saveSession(nil)
        }
        session = nil
        accountStore = nil
        syncEngine.reset()

        memos = []
        pagination = nil
        categories = []
        tags = []
        activityStats = nil
        onThisDay = nil
        recommendations = []
        selectedMemoId = nil
        selectedPendingId = nil
        detail.reset()
        isSelectingForCompose = false
        selectedComposeIds = []
        composerSources = nil
        editorTarget = nil
        trashMemos = []
        trashTotal = 0
        trashError = nil
        reviewCards = []
        reviewTotalDue = 0
        srSettings = nil
        oidcAccount = nil

        // Immediately wipe desktop widget views so switched accounts never leak snippets
        widget.reset()

        if let message {
            showToast(message, style: .warning)
        }
    }

    // MARK: - Refresh & Periodic Tick

    func refreshAllAfterAuth() async {
        guard let api = currentAPI else { return }
        async let userTask: () = refreshUserProfile(api: api)
        async let taxonomyTask: () = refreshTaxonomy(api: api)
        async let feedTask: () = reloadFeed()
        async let insightsTask: () = refreshInsights(api: api)
        async let srTask: () = refreshReviewSummary(api: api)
        async let syncTask: () = syncEngine.syncQueued()
        _ = await (userTask, taxonomyTask, feedTask, insightsTask, srTask, syncTask)
        await refreshWidgetIfNeeded(force: true)
    }

    func tick() {
        guard isAuthenticated, online, !asleep else { return }
        let today = AimoDateFormat.dayKey()
        if today != lastDayCheck {
            lastDayCheck = today
            Task { await refreshWidgetIfNeeded(force: true) }
        }
        // Automatically retry safe `.queued` items when online (never `.uncertain` or `.conflict`)
        if !syncEngine.isSyncing && syncEngine.queue.contains(where: { $0.state == .queued }) {
            Task { await syncEngine.syncQueued() }
        }
        if windowVisible, activeSection == .home,
           Date().timeIntervalSince(lastPollDate) >= 60 {
            lastPollDate = Date()
            Task { await pollForNewMemos() }
        }
    }

    func handleWakeOrReconnect() {
        guard isAuthenticated, online, !asleep else { return }
        Task {
            await syncEngine.syncQueued()
            await refreshWidgetIfNeeded(force: false)
            if windowVisible {
                await pollForNewMemos()
            }
        }
    }

    private func refreshUserProfile(api: AimoAPI) async {
        do {
            let user = try await api.getUserInfo()
            if var current = session {
                current.user = user
                session = current
                if useKeychain {
                    try? KeychainStore.saveSession(current)
                }
            }
            oidcAccount = try? await api.oidcAccount()
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {}
    }

    func updateNickname(_ nickname: String) async {
        guard let api = currentAPI else { return }
        do {
            let updated = try await api.updateNickname(nickname)
            if var current = session {
                current.user = updated
                session = current
                if useKeychain {
                    try? KeychainStore.saveSession(current)
                }
            }
            showToast("昵称已更新", style: .success)
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func refreshTaxonomy(api: AimoAPI? = nil) async {
        guard let api = api ?? currentAPI else { return }
        do {
            async let cats = api.getCategories()
            async let tagList = api.getTags()
            let (c, t) = try await (cats, tagList)
            categories = c
            tags = t
            accountStore?.saveTaxonomy(categories: c, tags: t)
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {}
    }

    /// Releases non-essential decoded thumbnails and secondary lists when the main window closes.
    func trimMemoryForClosedMainWindow() {
        detailTask?.cancel()
        InlineAudioPlayer.shared.stop()
        ImageThumbnailCache.shared.clearMemory()
        detail.backlinks = []
        detail.relatedMemos = []
        trashMemos = []
        if filter.isDefaultUnfilteredNewest && memos.count > 20 {
            memos = Array(memos.prefix(20))
            if let p = pagination {
                pagination = Pagination(total: p.total, page: 1, limit: p.limit, totalPages: p.totalPages)
            }
        }
    }

    @discardableResult
    func createCategory(name: String) async -> Category? {
        guard let api = currentAPI else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            let created = try await api.createCategory(name: trimmed)
            categories.append(created)
            accountStore?.saveTaxonomy(categories: categories, tags: tags)
            showToast("已创建分类「\(created.name)」", style: .success)
            return created
        } catch {
            showToast(error.localizedDescription, style: .error)
            return nil
        }
    }

    func renameCategory(_ category: Category, to newName: String) async {
        guard let api = currentAPI else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != category.name else { return }
        do {
            let updated = try await api.updateCategory(categoryId: category.categoryId, name: trimmed, color: category.color)
            if let idx = categories.firstIndex(where: { $0.categoryId == category.categoryId }) {
                categories[idx] = updated
            }
            accountStore?.saveTaxonomy(categories: categories, tags: tags)
            showToast("已重命名为「\(updated.name)」", style: .success)
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func deleteCategory(_ category: Category) async {
        guard let api = currentAPI else { return }
        do {
            try await api.deleteCategory(categoryId: category.categoryId)
            categories.removeAll { $0.categoryId == category.categoryId }
            accountStore?.saveTaxonomy(categories: categories, tags: tags)
            if filter.categoryId == category.categoryId {
                filter.categoryId = nil
                await reloadFeed()
            }
            showToast("已删除分类「\(category.name)」", style: .success)
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func refreshInsights(api: AimoAPI? = nil) async {
        guard let api = api ?? currentAPI else { return }
        do {
            async let statsTask = api.getActivityStats(days: 84)
            async let otdTask = api.getOnThisDay()
            async let recTask = api.getDailyRecommendations()
            let stats = try? await statsTask
            let otd = try? await otdTask
            let rec = try? await recTask
            if let stats {
                activityStats = stats
                accountStore?.saveActivityStats(stats)
            }
            if let otd {
                onThisDay = otd
                if let due = otd.dueCount {
                    reviewTotalDue = due
                }
            }
            if let rec {
                recommendations = rec.items
            }
        }
    }

    // MARK: - Feed & Detail (With cancellation & debounce to prevent races / request storms)

    func scheduleReloadFeed() {
        feedTask?.cancel()
        feedTask = Task { [weak self] in
            await self?.reloadFeed()
        }
    }

    func reloadFeed() async {
        guard let api = currentAPI else { return }
        feedGeneration += 1
        let gen = feedGeneration
        let activeFilter = filter

        isLoadingFeed = true
        feedError = nil
        defer {
            if feedGeneration == gen {
                isLoadingFeed = false
            }
        }

        do {
            let pageData = try await api.listMemos(filter: activeFilter, page: 1, limit: 20)
            guard !Task.isCancelled, feedGeneration == gen else { return }
            memos = pageData.items
            pagination = pageData.pagination
            lastPollDate = Date()
            if activeFilter.isDefaultUnfilteredNewest {
                accountStore?.saveRecentMemos(pageData.items)
            }
            if let currentId = selectedMemoId,
               let refreshed = pageData.items.first(where: { $0.memoId == currentId }) {
                detail.memo = refreshed
            }
        } catch let err as AimoError where err == .cancelled {
            return
        } catch is CancellationError {
            return
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {
            guard feedGeneration == gen else { return }
            feedError = error.localizedDescription
        }
    }

    func loadMoreMemos() async {
        guard let api = currentAPI,
              !isLoadingMore,
              let pagination,
              pagination.page < pagination.totalPages
        else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let next = try await api.listMemos(filter: filter, page: pagination.page + 1, limit: pagination.limit)
            let existingIds = Set(memos.map(\.memoId))
            let appended = next.items.filter { !existingIds.contains($0.memoId) }
            memos.append(contentsOf: appended)
            self.pagination = next.pagination
        } catch {}
    }

    func refreshIfStaleOnWindowReopen() {
        guard isAuthenticated, online, !asleep, activeSection == .home else { return }
        guard Date().timeIntervalSince(lastPollDate) >= 30 else { return }
        lastPollDate = Date()
        Task { await pollForNewMemos() }
    }

    func pollForNewMemos() async {
        guard let api = currentAPI,
              filter.isDefaultUnfilteredNewest
        else { return }
        guard let latest = memos.first else {
            await reloadFeed()
            return
        }
        do {
            let res = try await api.pollNewMemos(latestMemoId: latest.memoId, sortBy: filter.sortBy)
            lastPollDate = Date()
            guard res.hasNew, !res.items.isEmpty else { return }
            let incomingIds = Set(res.items.map(\.memoId))
            let rest = memos.filter { !incomingIds.contains($0.memoId) }
            memos = res.items + rest
            accountStore?.saveRecentMemos(memos)
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {}
    }

    func selectMemo(_ memoId: String?) {
        detailTask?.cancel()
        selectedPendingId = nil
        selectedMemoId = memoId
        guard let memoId else {
            detail.reset()
            return
        }
        if let local = memos.first(where: { $0.memoId == memoId }) {
            detail.memo = local
        }
        detail.backlinks = []
        detail.relatedMemos = []
        detailTask = Task { [weak self] in
            // 120ms debounce so holding Up/Down arrow across 15 notes fires 1 detail request instead of 45
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.loadMemoDetail(memoId: memoId)
        }
    }

    func selectPendingItem(_ pendingId: String?) {
        detailTask?.cancel()
        selectedMemoId = nil
        detail.reset()
        selectedPendingId = pendingId
    }

    func selectAdjacentMemo(delta: Int) {
        guard activeSection == .home, editorTarget == nil else { return }
        enum RowRef: Equatable {
            case pending(String)
            case memo(String)
        }
        let rows: [RowRef] = inlinePendingCreates.map { .pending($0.id) } + memos.map { .memo($0.memoId) }
        guard !rows.isEmpty else { return }

        let current: RowRef? = if let pid = selectedPendingId {
            .pending(pid)
        } else if let mid = selectedMemoId {
            .memo(mid)
        } else {
            nil
        }

        let targetIdx: Int
        if let current, let idx = rows.firstIndex(of: current) {
            targetIdx = max(0, min(rows.count - 1, idx + delta))
        } else {
            targetIdx = delta >= 0 ? 0 : rows.count - 1
        }
        switch rows[targetIdx] {
        case .pending(let id): selectPendingItem(id)
        case .memo(let id): selectMemo(id)
        }
    }

    func openEditorForMemo(_ memo: Memo) {
        if let pending = pendingEdit(for: memo.memoId) {
            if pending.state == .syncing {
                showToast("该笔记正在同步中，请稍候再编辑", style: .warning)
                return
            }
            activeSection = .home
            editorTarget = EditorTarget(mode: .editPending(pending))
            return
        }
        activeSection = .home
        editorTarget = EditorTarget(mode: .edit(memo))
    }

    func editCurrentSelection() {
        guard isAuthenticated else { return }
        if let pending = selectedPendingItem, pending.state != .syncing {
            activeSection = .home
            editorTarget = EditorTarget(mode: .editPending(pending))
        } else if let memo = selectedMemoDetail {
            openEditorForMemo(memo)
        }
    }

    func handleWindowDrop(fileURLs: [URL], imagePayloads: [DroppedMediaPayload]) {
        handleSystemServiceCapture(text: nil, fileURLs: fileURLs, imagePayloads: imagePayloads)
    }

    func handleSystemServiceCapture(text: String?, fileURLs: [URL], imagePayloads: [DroppedMediaPayload]) {
        let trimmedText = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = (trimmedText?.isEmpty == false)
        guard isAuthenticated, (hasText || !fileURLs.isEmpty || !imagePayloads.isEmpty) else { return }
        activeSection = .home
        if editorTarget != nil {
            incomingCaptureSubject.send((hasText ? trimmedText : nil, fileURLs, imagePayloads))
        } else {
            editorTarget = EditorTarget(
                mode: .create,
                initialText: trimmedText ?? "",
                initialDroppedFiles: fileURLs,
                initialDroppedMedia: imagePayloads
            )
        }
    }

    /// Toggles a Markdown checklist item optimistically with optimistic concurrency guard.
    func toggleChecklist(in memo: Memo, index: Int) async {
        guard let api = currentAPI,
              let updatedContent = MarkdownParser.togglingChecklistItem(in: memo.content, at: index)
        else { return }

        let previousMemo = memo
        var optimistic = memo
        optimistic.content = updatedContent
        if let idx = memos.firstIndex(where: { $0.memoId == memo.memoId }) {
            memos[idx] = optimistic
        }
        if selectedMemoId == memo.memoId {
            detail.memo = optimistic
        }

        do {
            let saved = try await api.updateMemo(
                memoId: memo.memoId,
                content: updatedContent,
                categoryId: memo.categoryId,
                tags: memo.tags?.map(\.name) ?? [],
                attachmentIds: memo.attachments?.map(\.attachmentId) ?? [],
                relationIds: memo.relations?.map(\.memoId) ?? [],
                isPublic: memo.isPublic ?? false,
                source: memo.source,
                expectedUpdatedAt: memo.updatedAt
            )
            if let idx = memos.firstIndex(where: { $0.memoId == saved.memoId }) {
                memos[idx] = saved
            }
            if selectedMemoId == saved.memoId {
                detail.memo = saved
            }
            if filter.isDefaultUnfilteredNewest {
                accountStore?.saveRecentMemos(memos)
            }
        } catch let err as AimoError where err == .writeConflict {
            showToast("笔记已在其他端修改，已为你刷新最新内容", style: .warning)
            await loadMemoDetail(memoId: memo.memoId)
        } catch {
            // Rollback optimistic change on failure
            if let idx = memos.firstIndex(where: { $0.memoId == previousMemo.memoId }) {
                memos[idx] = previousMemo
            }
            if selectedMemoId == previousMemo.memoId {
                detail.memo = previousMemo
            }
            showToast("更新待办失败：\(error.localizedDescription)", style: .error)
        }
    }

    func exportMarkdown(for items: [Memo]) {
        guard !items.isEmpty else {
            showToast("请先选择至少 1 条笔记", style: .warning)
            return
        }
        let content = MarkdownExportLogic.exportMemos(items, categoryMap: categoryNameById)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = MarkdownExportLogic.suggestedFilename(for: items)
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try content.write(to: dest, atomically: true, encoding: .utf8)
            showToast("已导出 \(items.count) 条笔记至 \(dest.lastPathComponent)", style: .success)
        } catch {
            showToast("导出失败：\(error.localizedDescription)", style: .error)
        }
    }

    func exportSelectedMemosAsMarkdown() {
        let lookup = Dictionary(uniqueKeysWithValues: memos.map { ($0.memoId, $0) })
        let items = selectedComposeIds.compactMap { lookup[$0] }
        exportMarkdown(for: items)
    }

    var selectedPendingItem: PendingSyncItem? {
        guard let selectedPendingId else { return nil }
        return syncEngine.queue.first(where: { $0.id == selectedPendingId })
    }

    /// Pending newly-created notes that should appear inline at the top of the main memo feed.
    var inlinePendingCreates: [PendingSyncItem] {
        guard activeSection == .home else { return [] }
        return syncEngine.queue.filter { item in
            guard item.mode == "create" else { return false }
            if let catFilter = filter.categoryId {
                if catFilter == MemoFilter.uncategorizedSentinel {
                    if item.categoryId != nil && !(item.categoryId?.isEmpty ?? true) { return false }
                } else if item.categoryId != catFilter {
                    return false
                }
            }
            if !filter.tagNames.isEmpty {
                let lower = Set(item.tags.map { $0.lowercased() })
                if !filter.tagNames.allSatisfy({ lower.contains($0.lowercased()) }) { return false }
            }
            let q = filter.search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !q.isEmpty && !item.content.lowercased().contains(q) { return false }
            return true
        }
    }

    /// Latest pending edit for a given cloud memoId, if any (O(1) dictionary lookup).
    func pendingEdit(for memoId: String) -> PendingSyncItem? {
        syncEngine.pendingEditByMemoId[memoId]
    }

    func openMemoFromExternal(memoId: String) {
        activeSection = .home
        onOpenMainWindow?(.home, memoId)
        selectMemo(memoId)
    }

    func loadMemoDetail(memoId: String) async {
        guard let api = currentAPI, AimoProtocol.validMemoId(memoId) else { return }
        detail.isLoading = true
        defer {
            if selectedMemoId == memoId {
                detail.isLoading = false
            }
        }
        do {
            let full = try await api.getMemo(memoId: memoId)
            guard !Task.isCancelled, selectedMemoId == memoId else { return }
            detail.memo = full
            if let idx = memos.firstIndex(where: { $0.memoId == memoId }) {
                memos[idx] = full
            }
            async let bl = api.getBacklinks(memoId: memoId)
            async let rel = api.getRelatedMemos(memoId: memoId)
            let (fetchedBl, fetchedRel) = await ((try? bl) ?? [], (try? rel) ?? [])
            guard !Task.isCancelled, selectedMemoId == memoId else { return }
            detail.backlinks = fetchedBl
            detail.relatedMemos = fetchedRel
        } catch let err as AimoError where err == .cancelled {
            return
        } catch is CancellationError {
            return
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {
            if detail.memo == nil {
                showToast(error.localizedDescription, style: .error)
            }
        }
    }

    // MARK: - Share Link & Visibility

    func copyShareLink(for memo: Memo) {
        let base = session?.origin ?? origin
        let link = AimoProtocol.shareURL(for: memo.memoId, origin: base)
        if memo.isPublic == true {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link, forType: .string)
            showToast("已复制公开分享链接", style: .success)
        } else {
            Task { await setMemoPublic(memo, isPublic: true, copyLink: true) }
        }
    }

    func setMemoPublic(_ memo: Memo, isPublic: Bool, copyLink: Bool = false) async {
        guard let api = currentAPI else { return }
        do {
            let updated = try await api.updateMemo(
                memoId: memo.memoId,
                content: memo.content,
                categoryId: memo.categoryId,
                tags: memo.tags?.map(\.name) ?? [],
                attachmentIds: memo.attachments?.map(\.attachmentId) ?? [],
                relationIds: memo.relations?.map(\.memoId) ?? [],
                isPublic: isPublic,
                source: memo.source,
                expectedUpdatedAt: memo.updatedAt
            )
            if let idx = memos.firstIndex(where: { $0.memoId == updated.memoId }) {
                memos[idx] = updated
            }
            if selectedMemoId == updated.memoId {
                selectedMemoDetail = updated
            }
            if filter.isDefaultUnfilteredNewest {
                accountStore?.saveRecentMemos(memos)
            }
            if copyLink && isPublic {
                let link = AimoProtocol.shareURL(for: updated.memoId, origin: session?.origin ?? origin)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(link, forType: .string)
                showToast("已设为公开并复制分享链接", style: .success)
            } else {
                showToast(isPublic ? "已设为公开笔记" : "已改为仅自己可见", style: .success)
            }
        } catch let err as AimoError where err == .writeConflict {
            showToast("云端笔记已更新，正在刷新后重试", style: .warning)
            await loadMemoDetail(memoId: memo.memoId)
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    // MARK: - Delete & Trash

    func deleteMemo(_ memo: Memo) async {
        guard let api = currentAPI else { return }
        do {
            try await api.deleteMemo(memoId: memo.memoId)
            memos.removeAll { $0.memoId == memo.memoId }
            if let p = pagination, p.total > 0 {
                pagination = Pagination(total: p.total - 1, page: p.page, limit: p.limit, totalPages: p.totalPages)
            }
            if selectedMemoId == memo.memoId {
                selectMemo(nil)
            }
            accountStore?.saveRecentMemos(memos)
            showToast("笔记已移至回收站", style: .success, actionTitle: "撤销") { [weak self] in
                Task { await self?.restoreFromTrash(memo) }
            }
            Task { await refreshInsights() }
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func loadTrash(keyword: String? = nil, page: Int = 1) async {
        guard let api = currentAPI else { return }
        if page == 1 {
            isLoadingTrash = true
            trashError = nil
        } else {
            guard !isLoadingMoreTrash else { return }
            isLoadingMoreTrash = true
        }
        defer {
            isLoadingTrash = false
            isLoadingMoreTrash = false
        }
        do {
            let res = try await api.listTrash(page: page, pageSize: 20, keyword: keyword)
            if page == 1 {
                trashMemos = res.list
            } else {
                let existing = Set(trashMemos.map(\.memoId))
                trashMemos.append(contentsOf: res.list.filter { !existing.contains($0.memoId) })
            }
            trashTotal = res.total
            trashPage = res.page
            trashTotalPages = max(1, res.totalPages)
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {
            trashError = error.localizedDescription
        }
    }

    func restoreFromTrash(_ memo: Memo) async {
        guard let api = currentAPI else { return }
        do {
            try await api.restoreMemo(memoId: memo.memoId)
            trashMemos.removeAll { $0.memoId == memo.memoId }
            trashTotal = max(0, trashTotal - 1)
            showToast("笔记已恢复", style: .success)
            await reloadFeed()
            Task { await refreshInsights() }
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func permanentlyDeleteFromTrash(_ memo: Memo) async {
        guard let api = currentAPI else { return }
        do {
            try await api.permanentlyDeleteMemo(memoId: memo.memoId)
            trashMemos.removeAll { $0.memoId == memo.memoId }
            trashTotal = max(0, trashTotal - 1)
            showToast("已彻底删除笔记", style: .success)
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    private func handleSyncedMemo(_ memo: Memo, isCreate: Bool) {
        if let idx = memos.firstIndex(where: { $0.memoId == memo.memoId }) {
            memos[idx] = memo
        } else if isCreate && filter.isDefaultUnfilteredNewest {
            memos.insert(memo, at: 0)
            if let p = pagination {
                pagination = Pagination(total: p.total + 1, page: p.page, limit: p.limit, totalPages: p.totalPages)
            }
        }
        if selectedMemoId == memo.memoId || (isCreate && selectedPendingId != nil && selectedPendingItem == nil) {
            selectedPendingId = nil
            selectedMemoId = memo.memoId
            selectedMemoDetail = memo
        }
        if filter.isDefaultUnfilteredNewest {
            accountStore?.saveRecentMemos(memos)
        }
        Task {
            await refreshTaxonomy()
            await refreshInsights()
        }
    }

    // MARK: - Composer Multi-Select

    func toggleComposeSelection(_ memoId: String) {
        if let idx = selectedComposeIds.firstIndex(of: memoId) {
            selectedComposeIds.remove(at: idx)
        } else {
            selectedComposeIds.append(memoId)
        }
    }

    func openComposerWithSelected() {
        let lookup = Dictionary(uniqueKeysWithValues: memos.map { ($0.memoId, $0) })
        let items = selectedComposeIds.compactMap { lookup[$0] }
        guard !items.isEmpty else {
            showToast("请先选择至少 1 条笔记进行组合写作", style: .warning)
            return
        }
        composerSources = items
        isSelectingForCompose = false
        selectedComposeIds = []
    }

    // MARK: - Media Preview

    func openPreview(attachments: [Attachment], index: Int) {
        previewAttachments = attachments
        previewIndex = max(0, min(index, attachments.count - 1))
        isPreviewPresented = !attachments.isEmpty
    }

    // MARK: - Spaced Repetition

    func refreshReviewSummary(api: AimoAPI? = nil) async {
        guard let api = api ?? currentAPI else { return }
        async let settingsTask = api.getSRSettings()
        async let statsTask = api.getSRStats()
        async let dueTask = api.getDueCards()
        if let s = try? await settingsTask { srSettings = s }
        if let st = try? await statsTask { srTotalCards = st.totalCards }
        if let due = try? await dueTask {
            reviewCards = due.cards
            reviewTotalDue = due.totalDue
            reviewDailyLimit = due.dailyLimit
            reviewIndex = 0
            reviewFlipped = false
        }
    }

    func loadDueReviewCards() async {
        guard let api = currentAPI else { return }
        reviewLoading = true
        reviewError = nil
        defer { reviewLoading = false }
        do {
            async let settingsTask = api.getSRSettings()
            async let dueTask = api.getDueCards()
            async let statsTask = api.getSRStats()
            srSettings = try? await settingsTask
            srTotalCards = (try? await statsTask)?.totalCards ?? srTotalCards
            let due = try await dueTask
            reviewCards = due.cards
            reviewTotalDue = due.totalDue
            reviewDailyLimit = due.dailyLimit
            reviewIndex = 0
            reviewFlipped = false
            reviewCompletedCount = 0
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {
            reviewError = error.localizedDescription
        }
    }

    var currentReviewCard: SRCard? {
        guard reviewIndex >= 0, reviewIndex < reviewCards.count else { return nil }
        return reviewCards[reviewIndex]
    }

    func submitReview(quality: SRReviewQuality) async {
        guard let api = currentAPI, let card = currentReviewCard, !reviewSubmitting else { return }
        reviewSubmitting = true
        defer { reviewSubmitting = false }
        do {
            _ = try await api.reviewCard(
                cardId: card.cardId,
                quality: quality,
                expectedNextReviewAt: card.nextReviewAt
            )
            reviewFlipped = false
            if quality != .skip {
                reviewCompletedCount += 1
                reviewTotalDue = max(0, reviewTotalDue - 1)
            }
            reviewIndex += 1
            // Keep desktop widget due count in sync
            if let snap = widget.snapshot {
                let updated = WidgetSnapshot(
                    dayKey: snap.dayKey,
                    uid: snap.uid,
                    dueCount: reviewTotalDue,
                    cards: snap.cards,
                    updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
                )
                widget.snapshot = updated
                accountStore?.saveWidgetSnapshot(updated)
            }
        } catch let err as AimoError where err == .writeConflict {
            showToast("该卡片已在其他端完成评分，已为你刷新队列", style: .warning)
            await loadDueReviewCards()
        } catch let err as AimoError where err == .expired {
            handleSessionExpired()
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func updateSRSettings(enabled: Bool, dailyLimit: Int) async {
        guard let api = currentAPI else { return }
        do {
            srSettings = try await api.updateSRSettings(enabled: enabled, dailyLimit: dailyLimit)
            showToast("复习设置已保存", style: .success)
            await loadDueReviewCards()
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    func importExistingMemosToSR() async {
        guard let api = currentAPI else { return }
        do {
            let res = try await api.importExistingMemosToSR()
            showToast("已导入 \(res.imported) 条笔记（跳过 \(res.skipped) 条）", style: .success)
            await loadDueReviewCards()
        } catch {
            showToast(error.localizedDescription, style: .error)
        }
    }

    // MARK: - Desktop Widget Data & Quick Save

    static func buildWidgetCards(onThisDay: OnThisDayResponse?, recommendations: [Memo]) -> [WidgetReviewCard] {
        var seen = Set<String>()
        var result: [WidgetReviewCard] = []

        for item in onThisDay?.items ?? [] {
            guard !seen.contains(item.memoId) else { continue }
            seen.insert(item.memoId)
            let clean = item.content.trimmingCharacters(in: .whitespacesAndNewlines)
            result.append(WidgetReviewCard(
                memoId: item.memoId,
                badge: "\(item.year) 年今日",
                dateText: AimoDateFormat.relativeOrShort(item.createdAt),
                snippet: clean.isEmpty ? "无正文内容" : clean
            ))
            if result.count >= 12 { return result }
        }

        for memo in recommendations {
            guard !seen.contains(memo.memoId) else { continue }
            seen.insert(memo.memoId)
            result.append(WidgetReviewCard(
                memoId: memo.memoId,
                badge: "每日推荐",
                dateText: AimoDateFormat.relativeOrShort(memo.createdAt),
                snippet: memo.plainSummary
            ))
            if result.count >= 12 { return result }
        }
        return result
    }

    func refreshWidgetIfNeeded(force: Bool) async {
        guard let api = currentAPI, let session else { return }
        let today = AimoDateFormat.dayKey()
        if !force, let snap = widget.snapshot, snap.dayKey == today, snap.uid == session.user.uid {
            return
        }
        do {
            async let otdTask = api.getOnThisDay()
            async let recTask = api.getDailyRecommendations()
            let otd = try? await otdTask
            let rec = try? await recTask
            guard self.session?.user.uid == session.user.uid else { return }

            let cards = Self.buildWidgetCards(onThisDay: otd, recommendations: rec?.items ?? [])
            let due = otd?.dueCount ?? reviewTotalDue
            let snapshot = WidgetSnapshot(
                dayKey: today,
                uid: session.user.uid,
                dueCount: due,
                cards: cards,
                updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
            )
            widget.snapshot = snapshot
            widget.cardIndex = min(widget.cardIndex, max(0, cards.count - 1))
            accountStore?.saveWidgetSnapshot(snapshot)
            widget.status = nil
        }
    }

    func updateWidgetDraft(_ text: String) {
        widget.draftText = text
        widgetDraftSaveTask?.cancel()
        if text.isEmpty {
            accountStore?.saveWidgetDraft("")
            return
        }
        let store = accountStore
        widgetDraftSaveTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            store?.saveWidgetDraft(text)
        }
    }

    func submitWidgetQuickNote() async {
        guard !widget.saving, session != nil else { return }
        let trimmed = widget.draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        widget.saving = true
        widget.status = nil
        defer { widget.saving = false }

        do {
            let item = try syncEngine.enqueueCreate(
                content: trimmed,
                categoryId: nil,
                tags: [],
                relationIds: [],
                isPublic: false
            )
            updateWidgetDraft("")
            await syncEngine.syncQueued()
            if let remaining = syncEngine.queue.first(where: { $0.id == item.id }) {
                widget.status = remaining.hint
            } else {
                widget.composeMode = false
                widget.status = "已保存私密笔记"
            }
        } catch {
            widget.status = error.localizedDescription
        }
    }

    // MARK: - Toast

    func showToast(
        _ message: String,
        style: ToastItem.Style = .info,
        actionTitle: String? = nil,
        onAction: (() -> Void)? = nil
    ) {
        toastCenter.show(message, style: style, actionTitle: actionTitle, onAction: onAction)
    }
}
