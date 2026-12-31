import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Thread-safe accumulator used when decoding NSItemProvider drag payloads off the main thread.
private final class DropPayloadAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var fileURLs: [URL] = []
    private var mediaPayloads: [DroppedMediaPayload] = []

    func addFileURL(_ url: URL) {
        lock.lock()
        fileURLs.append(url)
        lock.unlock()
    }

    func addMedia(_ payload: DroppedMediaPayload) {
        lock.lock()
        mediaPayloads.append(payload)
        lock.unlock()
    }

    func snapshot() -> ([URL], [DroppedMediaPayload]) {
        lock.lock()
        defer { lock.unlock() }
        return (fileURLs, mediaPayloads)
    }
}

struct HomeWorkspaceView: View {
    @ObservedObject var app: AppCoordinator
    @State private var searchInput = ""
    @FocusState private var searchFocused: Bool
    @State private var tagSearchInput = ""
    @State private var showAllTags = false
    @State private var showDateRangePopover = false
    @State private var customStartDate = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var customEndDate = Date()

    @State private var newCategoryName = ""
    @State private var showNewCategoryAlert = false
    @State private var renamingCategory: Category?
    @State private var renameCategoryText = ""
    @State private var confirmDeleteCategory: Category?
    @State private var confirmDeleteMemo: Memo?
    @State private var showInsightsStrip = true
    @State private var isDropTargeted = false

    private var filteredSidebarTags: [Tag] {
        let q = tagSearchInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = q.isEmpty ? app.tags : app.tags.filter { $0.name.lowercased().contains(q) }
        if showAllTags || !q.isEmpty {
            return base
        }
        return Array(base.prefix(24))
    }

    var body: some View {
        ZStack {
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 224)

                Rectangle()
                    .fill(Theme.hairline)
                    .frame(width: 1)
                    .ignoresSafeArea()

                if app.activeSection == .home {
                    memoFeedColumn
                        .frame(minWidth: 360, idealWidth: 420, maxWidth: 490)

                    Rectangle()
                        .fill(Theme.hairline)
                        .frame(width: 1)
                        .ignoresSafeArea()

                    rightPane
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    centerColumn
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.canvas)

            if isDropTargeted {
                dropOverlay
            }
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleWindowDrop(providers)
        }
        .onAppear {
            searchInput = app.filter.search
        }
        .onChange(of: app.filter.search) { _, newValue in
            if searchInput != newValue {
                searchInput = newValue
            }
        }
        .onReceive(app.focusSearchSubject) {
            searchFocused = true
        }
        .alert("新建分类", isPresented: $showNewCategoryAlert) {
            TextField("分类名称", text: $newCategoryName)
            Button("取消", role: .cancel) { newCategoryName = "" }
            Button("创建") {
                let name = newCategoryName
                newCategoryName = ""
                Task { _ = await app.createCategory(name: name) }
            }
        }
        .alert(
            "重命名分类",
            isPresented: Binding(
                get: { renamingCategory != nil },
                set: { if !$0 { renamingCategory = nil } }
            ),
            presenting: renamingCategory
        ) { cat in
            TextField("新分类名称", text: $renameCategoryText)
            Button("取消", role: .cancel) { renamingCategory = nil }
            Button("保存") {
                let nextName = renameCategoryText
                renamingCategory = nil
                Task { await app.renameCategory(cat, to: nextName) }
            }
        } message: { cat in
            Text("修改分类「\(cat.name)」的名称")
        }
        .alert(
            "删除分类？",
            isPresented: Binding(
                get: { confirmDeleteCategory != nil },
                set: { if !$0 { confirmDeleteCategory = nil } }
            ),
            presenting: confirmDeleteCategory
        ) { cat in
            Button("取消", role: .cancel) { confirmDeleteCategory = nil }
            Button("删除", role: .destructive) {
                confirmDeleteCategory = nil
                Task { await app.deleteCategory(cat) }
            }
        } message: { cat in
            Text("分类「\(cat.name)」将被删除，分类下的笔记会保留在未分类中。")
        }
        .alert(
            "移至回收站？",
            isPresented: Binding(
                get: { confirmDeleteMemo != nil },
                set: { if !$0 { confirmDeleteMemo = nil } }
            ),
            presenting: confirmDeleteMemo
        ) { memo in
            Button("取消", role: .cancel) { confirmDeleteMemo = nil }
            Button("删除", role: .destructive) {
                confirmDeleteMemo = nil
                Task { await app.deleteMemo(memo) }
            }
        } message: { memo in
            Text("「\(String(memo.firstLineTitle.prefix(32)))」将被移入回收站。")
        }
    }

    // MARK: - Window Drag & Drop Overlay + Handler

    private var dropOverlay: some View {
        ZStack {
            Theme.canvas.opacity(0.76)
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Theme.accentSoft)
                        .frame(width: 68, height: 68)
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                }
                Text(app.editorTarget != nil ? "松开即可将图片 / 文件添加到当前笔记" : "松开即可拖入图片 / 文件新建笔记")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)
                Text("支持 Finder 文件、桌面截图及浏览器图片")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
            )
            .shadow(color: Theme.floatShadow, radius: 22, y: 8)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func handleWindowDrop(_ providers: [NSItemProvider]) -> Bool {
        guard app.isAuthenticated, !providers.isEmpty else { return false }
        let matching = providers.filter {
            $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || $0.hasItemConformingToTypeIdentifier(UTType.image.identifier)
        }
        guard !matching.isEmpty else { return false }

        let group = DispatchGroup()
        let acc = DropPayloadAccumulator()

        for (index, provider) in matching.enumerated() {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                group.enter()
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    defer { group.leave() }
                    if let url = item as? URL, url.isFileURL {
                        acc.addFileURL(url)
                    } else if let data = item as? Data,
                              let url = URL(dataRepresentation: data, relativeTo: nil),
                              url.isFileURL {
                        acc.addFileURL(url)
                    } else if let nsurl = item as? NSURL, let url = nsurl as URL?, url.isFileURL {
                        acc.addFileURL(url)
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                let targetType: UTType
                let ext: String
                let mime: String
                if provider.hasItemConformingToTypeIdentifier(UTType.png.identifier) {
                    targetType = .png; ext = "png"; mime = "image/png"
                } else if provider.hasItemConformingToTypeIdentifier(UTType.jpeg.identifier) {
                    targetType = .jpeg; ext = "jpg"; mime = "image/jpeg"
                } else if provider.hasItemConformingToTypeIdentifier(UTType.tiff.identifier) {
                    targetType = .tiff; ext = "png"; mime = "image/png"
                } else {
                    targetType = .image; ext = "png"; mime = "image/png"
                }
                let baseName = provider.suggestedName ?? "dropped-\(Int(Date().timeIntervalSince1970))-\(index + 1)"
                group.enter()
                provider.loadDataRepresentation(forTypeIdentifier: targetType.identifier) { data, _ in
                    defer { group.leave() }
                    guard let data, !data.isEmpty else { return }
                    let finalData: Data
                    if targetType == .tiff || targetType == .image,
                       let rep = NSBitmapImageRep(data: data),
                       let png = rep.representation(using: .png, properties: [:]) {
                        finalData = png
                    } else {
                        finalData = data
                    }
                    let cleanName = baseName.lowercased().hasSuffix(".\(ext)") ? baseName : "\(baseName).\(ext)"
                    acc.addMedia(DroppedMediaPayload(data: finalData, filename: cleanName, mimeType: mime))
                }
            }
        }

        group.notify(queue: .main) {
            let (urls, media) = acc.snapshot()
            Task { @MainActor in
                app.handleWindowDrop(fileURLs: urls, imagePayloads: media)
            }
        }
        return true
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 30)

            HStack(spacing: 9) {
                BrandLogoMark(size: 26, cornerRadius: 7)
                Text("Aimo")
                    .font(.system(size: 18, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                AimoIconButton(
                    systemName: app.appearance.iconName,
                    helpText: "外观：\(app.appearance.label)（点击切换）",
                    size: 28,
                    iconSize: 13.5
                ) {
                    app.appearance = app.appearance.next()
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    // Primary Navigation
                    VStack(spacing: 3) {
                        sidebarNavRow(
                            title: "笔记列表",
                            icon: "note.text",
                            badge: (app.pagination?.total ?? app.memos.count) + app.inlinePendingCreates.count,
                            selected: app.activeSection == .home && !app.filter.hasActiveFilters
                        ) {
                            app.activeSection = .home
                            app.filter = MemoFilter()
                            searchInput = ""
                            app.scheduleReloadFeed()
                        }

                        sidebarNavRow(
                            title: "复习卡片",
                            icon: "clock.arrow.circlepath",
                            badge: app.reviewTotalDue > 0 ? app.reviewTotalDue : nil,
                            highlightBadge: app.reviewTotalDue > 0,
                            selected: app.activeSection == .review
                        ) {
                            app.activeSection = .review
                            Task { await app.loadDueReviewCards() }
                        }

                        sidebarNavRow(
                            title: "待同步",
                            icon: "arrow.triangle.2.circlepath",
                            badge: app.syncEngine.activeCount > 0 ? app.syncEngine.activeCount : nil,
                            highlightBadge: app.syncEngine.conflictOrUncertainCount > 0,
                            selected: app.activeSection == .pending
                        ) {
                            app.activeSection = .pending
                        }

                        sidebarNavRow(
                            title: "回收站",
                            icon: "trash",
                            badge: app.trashTotal > 0 ? app.trashTotal : nil,
                            selected: app.activeSection == .trash
                        ) {
                            app.activeSection = .trash
                            Task { await app.loadTrash(page: 1) }
                        }
                    }

                    // Compact 12-week heatmap (Equatable)
                    ActivityHeatmapView(
                        stats: app.activityStats,
                        selectedDate: app.filter.startDate
                    ) { date in
                        app.activeSection = .home
                        if let date {
                            let start = Calendar.current.startOfDay(for: date)
                            let end = Calendar.current.date(byAdding: .day, value: 1, to: start)?.addingTimeInterval(-1)
                            app.filter.startDate = start
                            app.filter.endDate = end
                        } else {
                            app.filter.startDate = nil
                            app.filter.endDate = nil
                        }
                        app.scheduleReloadFeed()
                    }
                    .equatable()

                    // Categories (with right-click rename & delete)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("分类")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Theme.textTertiary)
                            Spacer()
                            AimoIconButton(systemName: "plus", helpText: "新建分类", size: 22, iconSize: 11) {
                                showNewCategoryAlert = true
                            }
                        }
                        .padding(.horizontal, 8)

                        sidebarNavRow(
                            title: "未分类",
                            icon: "tray",
                            compact: true,
                            selected: app.activeSection == .home && app.filter.categoryId == MemoFilter.uncategorizedSentinel
                        ) {
                            app.activeSection = .home
                            app.filter.categoryId =
                                app.filter.categoryId == MemoFilter.uncategorizedSentinel
                                ? nil
                                : MemoFilter.uncategorizedSentinel
                            app.scheduleReloadFeed()
                        }

                        ForEach(app.categories) { cat in
                            sidebarNavRow(
                                title: cat.name,
                                icon: "folder",
                                compact: true,
                                selected: app.activeSection == .home && app.filter.categoryId == cat.categoryId
                            ) {
                                app.activeSection = .home
                                app.filter.categoryId = app.filter.categoryId == cat.categoryId ? nil : cat.categoryId
                                app.scheduleReloadFeed()
                            }
                            .contextMenu {
                                Button("重命名分类") {
                                    renameCategoryText = cat.name
                                    renamingCategory = cat
                                }
                                Divider()
                                Button("删除分类", role: .destructive) {
                                    confirmDeleteCategory = cat
                                }
                            }
                        }
                    }

                    // Tags (searchable & expandable beyond 24/30)
                    if !app.tags.isEmpty {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                Text("标签（\(app.tags.count)）")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(Theme.textTertiary)
                                Spacer()
                                if app.tags.count > 24 && tagSearchInput.isEmpty {
                                    Button(showAllTags ? "收起" : "展开全部") {
                                        showAllTags.toggle()
                                    }
                                    .buttonStyle(.plain)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Theme.link)
                                }
                            }
                            .padding(.horizontal, 8)

                            if app.tags.count > 12 {
                                HStack(spacing: 5) {
                                    Image(systemName: "magnifyingglass")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Theme.textTertiary)
                                    TextField("筛选标签…", text: $tagSearchInput)
                                        .textFieldStyle(.plain)
                                        .font(.system(size: 11.5))
                                    if !tagSearchInput.isEmpty {
                                        Button { tagSearchInput = "" } label: {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(Theme.textTertiary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(height: 26)
                                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .padding(.horizontal, 4)
                            }

                            FlowWrapLayout(spacing: 6) {
                                ForEach(filteredSidebarTags) { tag in
                                    let active = app.filter.tagNames.contains(tag.name)
                                    Button {
                                        app.activeSection = .home
                                        if active {
                                            app.filter.tagNames.removeAll { $0 == tag.name }
                                        } else {
                                            app.filter.tagNames.append(tag.name)
                                        }
                                        app.scheduleReloadFeed()
                                    } label: {
                                        Text("#\(tag.name)")
                                            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                                            .foregroundStyle(active ? .white : Theme.textSecondary)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 4)
                                            .background(
                                                active ? Theme.accent : Theme.subtleSurface,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 4)
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }

            Rectangle().fill(Theme.hairline).frame(height: 1)

            // Pinned quiet footer
            HStack(spacing: 8) {
                Button {
                    app.onOpenSettings?()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13))
                        Text("设置")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.textSecondary)
                }
                .buttonStyle(.plain)
                .help("设置 (⌘,)")

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(app.online ? Theme.accent : Theme.warning)
                        .frame(width: 6.5, height: 6.5)
                    Text(app.online ? (app.session?.user.displayName ?? "在线") : "离线")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Theme.sidebar)
    }

    private func sidebarNavRow(
        title: String,
        icon: String,
        badge: Int? = nil,
        highlightBadge: Bool = false,
        compact: Bool = false,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: compact ? 13 : 14, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : Theme.textSecondary)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: compact ? 13 : 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                Spacer()
                if let badge {
                    Text("\(badge)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(highlightBadge ? .white : Theme.textTertiary)
                        .padding(.horizontal, highlightBadge ? 7 : 4)
                        .padding(.vertical, 1.5)
                        .background(
                            highlightBadge ? Theme.accent : .clear,
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, compact ? 7 : 8.5)
            .background(
                selected ? Theme.accentSoft : .clear,
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Center Column

    @ViewBuilder
    private var centerColumn: some View {
        switch app.activeSection {
        case .home:
            memoFeedColumn
        case .review:
            SpacedRepetitionView(app: app)
        case .pending:
            PendingQueueView(app: app)
        case .trash:
            TrashView(app: app)
        }
    }

    private var memoFeedColumn: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                // Editorial Header
                HStack(alignment: .center, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(feedTitle)
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(Theme.textPrimary)
                        let displayTotal = (app.pagination?.total ?? app.memos.count) + app.inlinePendingCreates.count
                        if displayTotal > 0 {
                            Text("\(displayTotal)")
                                .font(.system(size: 13, weight: .medium).monospacedDigit())
                                .foregroundStyle(Theme.textTertiary)
                        }
                    }

                    Spacer()

                    // Date Range Filter Popover
                    AimoIconButton(
                        systemName: "calendar",
                        helpText: "按日期范围筛选",
                        active: app.filter.startDate != nil || app.filter.endDate != nil
                    ) {
                        customStartDate = app.filter.startDate ?? Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
                        customEndDate = app.filter.endDate ?? Date()
                        showDateRangePopover.toggle()
                    }
                    .popover(isPresented: $showDateRangePopover) {
                        dateRangeFilterPopover
                    }

                    // Sort / Filter Menu
                    Menu {
                        ForEach(MemoSortField.allCases) { field in
                            Button {
                                app.filter.sortBy = field
                                app.scheduleReloadFeed()
                            } label: {
                                if app.filter.sortBy == field {
                                    Label(field.label, systemImage: "checkmark")
                                } else {
                                    Text(field.label)
                                }
                            }
                        }
                        Divider()
                        ForEach(SortOrder.allCases) { order in
                            Button {
                                app.filter.sortOrder = order
                                app.scheduleReloadFeed()
                            } label: {
                                if app.filter.sortOrder == order {
                                    Label(order.label, systemImage: "checkmark")
                                } else {
                                    Text(order.label)
                                }
                            }
                        }
                        if app.filter.hasActiveFilters {
                            Divider()
                            Button("清除全部筛选") {
                                app.filter = MemoFilter()
                                searchInput = ""
                                app.scheduleReloadFeed()
                            }
                        }
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(app.filter.hasActiveFilters ? Theme.accent : Theme.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("排序与筛选")

                    AimoIconButton(
                        systemName: "doc.on.doc",
                        helpText: "多选（组合写作 / 批量导出）",
                        active: app.isSelectingForCompose
                    ) {
                        app.isSelectingForCompose.toggle()
                        if !app.isSelectingForCompose { app.selectedComposeIds = [] }
                    }

                    AimoIconButton(systemName: "arrow.clockwise", helpText: "刷新 (⌘R)") {
                        app.scheduleReloadFeed()
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 10)

                // Soft Borderless Search Pill
                HStack(spacing: 8) {
                    Image(systemName: app.filter.semanticSearch ? "sparkles" : "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundStyle(app.filter.semanticSearch ? Theme.accent : Theme.textTertiary)

                    TextField(
                        app.filter.semanticSearch ? "语义搜索相关笔记… (⌘F)" : "搜索笔记 (⌘F)",
                        text: $searchInput
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .focused($searchFocused)
                    .onSubmit {
                        app.filter.search = searchInput
                        app.scheduleReloadFeed()
                    }

                    if !searchInput.isEmpty {
                        Button {
                            searchInput = ""
                            app.filter.search = ""
                            app.scheduleReloadFeed()
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }

                    Button {
                        app.filter.semanticSearch.toggle()
                        app.filter.search = searchInput
                        if !searchInput.trimmingCharacters(in: .whitespaces).isEmpty {
                            app.scheduleReloadFeed()
                        }
                    } label: {
                        Text("语义")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(app.filter.semanticSearch ? .white : Theme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3.5)
                            .background(
                                app.filter.semanticSearch ? Theme.accent : Theme.surface,
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .help("切换向量语义检索")
                }
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

                // Active filter pills or Multi-select Composer & Export Banner
                if app.isSelectingForCompose {
                    HStack(spacing: 8) {
                        Text("已选 \(app.selectedComposeIds.count) 条")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.link)
                        Spacer()
                        Button("取消") {
                            app.isSelectingForCompose = false
                            app.selectedComposeIds = []
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)

                        Button("导出 MD") {
                            app.exportSelectedMemosAsMarkdown()
                        }
                        .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                        .disabled(app.selectedComposeIds.isEmpty)

                        Button("组合写作") {
                            app.openComposerWithSelected()
                        }
                        .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                        .disabled(app.selectedComposeIds.isEmpty)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                } else if app.filter.hasActiveFilters {
                    HStack(spacing: 6) {
                        Image(systemName: "line.3.horizontal.decrease.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.accent)
                        Text(activeFilterSummary)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                        Spacer()
                        Button("清除") {
                            app.filter = MemoFilter()
                            searchInput = ""
                            app.scheduleReloadFeed()
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.link)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }

                // Feed Scroll Area (with automatic scroll-to-selection on Up/Down navigation)
                ScrollViewReader { scrollProxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 10) {
                            if !app.filter.hasActiveFilters && showInsightsStrip {
                                insightsCarousel
                            }

                            if let error = app.feedError {
                                HStack(spacing: 8) {
                                    Image(systemName: "wifi.exclamationmark")
                                        .foregroundStyle(Theme.warning)
                                    Text(error)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textSecondary)
                                    Spacer()
                                    Button("重试") {
                                        app.scheduleReloadFeed()
                                    }
                                    .buttonStyle(AimoTintedButtonStyle())
                                }
                                .padding(12)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }

                            if app.memos.isEmpty && app.inlinePendingCreates.isEmpty && !app.isLoadingFeed {
                                VStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(Theme.accentSoft)
                                            .frame(width: 56, height: 56)
                                        Image(systemName: "note.text")
                                            .font(.system(size: 24))
                                            .foregroundStyle(Theme.link)
                                    }
                                    Text(app.filter.hasActiveFilters ? "没有符合条件的笔记" : "还没有笔记")
                                        .font(.system(size: 15, weight: .semibold))
                                        .foregroundStyle(Theme.textPrimary)
                                    Text(app.filter.hasActiveFilters ? "试试调整关键词或清除筛选条件" : "按 ⌘N、点击右下角按钮，或直接拖入图片开始记录")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 70)
                            } else {
                                let catMap = app.categoryNameById
                                ForEach(app.inlinePendingCreates) { pending in
                                    PendingMemoCardRow(
                                        item: pending,
                                        categoryName: pending.categoryId.flatMap { catMap[$0] },
                                        isSelected: app.selectedPendingId == pending.id && app.editorTarget == nil,
                                        onSelect: {
                                            app.editorTarget = nil
                                            app.selectPendingItem(pending.id)
                                        },
                                        onEdit: {
                                            app.selectPendingItem(pending.id)
                                            app.editorTarget = EditorTarget(mode: .editPending(pending))
                                        },
                                        onRetry: {
                                            Task { await app.syncEngine.manualRetry(itemId: pending.id) }
                                        },
                                        onDiscard: {
                                            app.syncEngine.discard(itemId: pending.id)
                                            if app.selectedPendingId == pending.id {
                                                app.selectPendingItem(nil)
                                            }
                                        }
                                    )
                                    .id("pending:\(pending.id)")
                                }

                                ForEach(app.memos) { memo in
                                    MemoCardRow(
                                        memo: memo,
                                        categoryName: memo.categoryId.flatMap { catMap[$0] },
                                        pendingEdit: app.pendingEdit(for: memo.memoId),
                                        isSelected: app.selectedMemoId == memo.memoId && app.editorTarget == nil,
                                        isSelectingForCompose: app.isSelectingForCompose,
                                        isComposeChecked: app.selectedComposeIds.contains(memo.memoId),
                                        api: app.currentAPI,
                                        mediaCache: app.mediaCache,
                                        onSelect: {
                                            app.editorTarget = nil
                                            app.selectMemo(memo.memoId)
                                        },
                                        onToggleCompose: {
                                            if !app.isSelectingForCompose { app.isSelectingForCompose = true }
                                            app.toggleComposeSelection(memo.memoId)
                                        },
                                        onEdit: {
                                            app.selectMemo(memo.memoId)
                                            app.openEditorForMemo(memo)
                                        },
                                        onQuote: {
                                            app.editorTarget = EditorTarget(mode: .create, quotedMemo: memo)
                                        },
                                        onCopyShareLink: {
                                            app.copyShareLink(for: memo)
                                        },
                                        onTogglePublic: {
                                            Task { await app.setMemoPublic(memo, isPublic: !(memo.isPublic ?? false)) }
                                        },
                                        onExportMarkdown: {
                                            app.exportMarkdown(for: [memo])
                                        },
                                        onToggleChecklist: { idx in
                                            Task { await app.toggleChecklist(in: memo, index: idx) }
                                        },
                                        onDelete: { confirmDeleteMemo = memo },
                                        onTagTap: { tag in
                                            if !app.filter.tagNames.contains(tag) {
                                                app.filter.tagNames.append(tag)
                                                app.scheduleReloadFeed()
                                            }
                                        },
                                        onAttachmentTap: { atts, idx in
                                            app.openPreview(attachments: atts, index: idx)
                                        }
                                    )
                                    .id("memo:\(memo.memoId)")
                                }

                                if let page = app.pagination, page.page < page.totalPages {
                                    Button {
                                        Task { await app.loadMoreMemos() }
                                    } label: {
                                        HStack(spacing: 6) {
                                            if app.isLoadingMore { ProgressView().controlSize(.small) }
                                            Text(app.isLoadingMore ? "加载更多…" : "加载更多（\(app.memos.count)/\(page.total)）")
                                        }
                                        .frame(maxWidth: .infinity)
                                    }
                                    .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                                    .disabled(app.isLoadingMore)
                                    .padding(.top, 4)
                                    .onAppear {
                                        if !app.isLoadingMore {
                                            Task { await app.loadMoreMemos() }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 2)
                        .padding(.bottom, 76)
                    }
                    .onChange(of: app.selectedMemoId) { _, newId in
                        guard let newId else { return }
                        withAnimation(.easeInOut(duration: 0.14)) {
                            scrollProxy.scrollTo("memo:\(newId)")
                        }
                    }
                    .onChange(of: app.selectedPendingId) { _, newId in
                        guard let newId else { return }
                        withAnimation(.easeInOut(duration: 0.14)) {
                            scrollProxy.scrollTo("pending:\(newId)")
                        }
                    }
                }
            }
            .background(Theme.canvas)

            floatingBottomBar
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
        }
    }

    private var activeFilterSummary: String {
        var parts: [String] = []
        if let start = app.filter.startDate, let end = app.filter.endDate {
            let s = AimoDateFormat.dayKey(start)
            let e = AimoDateFormat.dayKey(end)
            parts.append(s == e ? s : "\(s) ~ \(e)")
        } else if let start = app.filter.startDate {
            parts.append("\(AimoDateFormat.dayKey(start)) 起")
        }
        if !app.filter.tagNames.isEmpty {
            parts.append(app.filter.tagNames.map { "#\($0)" }.joined(separator: " "))
        }
        if !app.filter.search.trimmingCharacters(in: .whitespaces).isEmpty {
            parts.append("「\(app.filter.search)」")
        }
        return parts.isEmpty ? "已启用筛选条件" : parts.joined(separator: " · ")
    }

    private var dateRangeFilterPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("按日期范围筛选")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            FlowWrapLayout(spacing: 6) {
                datePresetButton("全部时间") {
                    app.filter.startDate = nil
                    app.filter.endDate = nil
                    showDateRangePopover = false
                    app.scheduleReloadFeed()
                }
                datePresetButton("今天") {
                    let start = Calendar.current.startOfDay(for: Date())
                    applyDateRange(start: start, end: Date())
                }
                datePresetButton("近 7 天") {
                    let start = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                    applyDateRange(start: start, end: Date())
                }
                datePresetButton("近 30 天") {
                    let start = Calendar.current.date(byAdding: .day, value: -29, to: Calendar.current.startOfDay(for: Date())) ?? Date()
                    applyDateRange(start: start, end: Date())
                }
                datePresetButton("本月") {
                    let cal = Calendar.current
                    let comps = cal.dateComponents([.year, .month], from: Date())
                    let start = cal.date(from: comps) ?? Date()
                    applyDateRange(start: start, end: Date())
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                DatePicker("开始日期", selection: $customStartDate, displayedComponents: .date)
                    .font(.system(size: 12.5))
                DatePicker("结束日期", selection: $customEndDate, in: customStartDate..., displayedComponents: .date)
                    .font(.system(size: 12.5))
            }

            HStack {
                Spacer()
                Button("应用区间") {
                    let cal = Calendar.current
                    let start = cal.startOfDay(for: customStartDate)
                    let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: customEndDate))?.addingTimeInterval(-1) ?? customEndDate
                    applyDateRange(start: start, end: end)
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
            }
        }
        .padding(14)
        .frame(width: 270)
    }

    private func datePresetButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(AimoTintedButtonStyle())
    }

    private func applyDateRange(start: Date, end: Date) {
        app.filter.startDate = start
        app.filter.endDate = end
        showDateRangePopover = false
        app.scheduleReloadFeed()
    }

    private var feedTitle: String {
        if let catId = app.filter.categoryId {
            if catId == MemoFilter.uncategorizedSentinel { return "未分类" }
            if let name = app.categoryNameById[catId] { return name }
        }
        if let firstTag = app.filter.tagNames.first, app.filter.tagNames.count == 1 {
            return "#\(firstTag)"
        }
        return "笔记"
    }

    @ViewBuilder
    private var insightsCarousel: some View {
        let cards = app.insightCards
        if !cards.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(cards.prefix(6)) { card in
                        Button {
                            app.editorTarget = nil
                            app.selectMemo(card.memoId)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(card.badge)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundStyle(Theme.link)
                                    Spacer()
                                    Text(card.dateText)
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                Text(card.snippet)
                                    .font(.system(size: 13))
                                    .foregroundStyle(Theme.textPrimary)
                                    .lineSpacing(3)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .frame(width: 236, alignment: .leading)
                            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.bottom, 2)
        }
    }

    private var floatingBottomBar: some View {
        HStack(spacing: 8) {
            AimoIconButton(
                systemName: "rectangle.on.rectangle.angled",
                helpText: app.showDesktopWidget ? "隐藏桌面小组件 (⌥⌘W)" : "显示桌面小组件 (⌥⌘W)",
                tint: Theme.link,
                active: app.showDesktopWidget,
                size: 34,
                iconSize: 15
            ) {
                app.showDesktopWidget.toggle()
            }

            Spacer()

            Button {
                app.editorTarget = EditorTarget(mode: .create)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pencil.line")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("写笔记")
                }
            }
            .buttonStyle(AimoPrimaryButtonStyle(compact: false, pill: true))
            .help("新建笔记 (⌘N)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Theme.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        .shadow(color: Theme.floatShadow, radius: 14, y: 5)
    }

    // MARK: - Right Pane (Seamless Inline Editor OR Isolated Detail Reader)

    @ViewBuilder
    private var rightPane: some View {
        if let target = app.editorTarget {
            MemoEditorSheet(app: app, target: target, inline: true)
        } else if let pending = app.selectedPendingItem {
            pendingDetailColumn(pending)
        } else {
            MemoDetailReaderView(
                app: app,
                detail: app.detail,
                onRequestDelete: { memo in confirmDeleteMemo = memo }
            )
        }
    }

    private func pendingDetailColumn(_ item: PendingSyncItem) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(AimoDateFormat.fullStamp(item.createdAt))
                    .font(.system(size: 12.5).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                PendingStatePill(state: item.state, isEdit: false)
                Spacer()
                if item.state != .syncing {
                    Button("编辑") {
                        app.editorTarget = EditorTarget(mode: .editPending(item))
                    }
                    .buttonStyle(AimoTintedButtonStyle())

                    Button(item.state == .uncertain ? "确认并重发" : "立即同步") {
                        Task { await app.syncEngine.manualRetry(itemId: item.id) }
                    }
                    .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))

                    Button("放弃") {
                        app.syncEngine.discard(itemId: item.id)
                        app.selectPendingItem(nil)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.danger)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .padding(.horizontal, 26)
            .frame(height: Theme.headerHeight)
            .background(Theme.surface)

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill")
                            .foregroundStyle(Theme.warning)
                        Text(item.hint)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                    }
                    .padding(12)
                    .background(Theme.warningBg, in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                    if !item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MarkdownTextView(markdown: item.content, fontSize: 15.5, lineSpacing: 6.5)
                    } else {
                        Text("（纯附件笔记）")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.textTertiary)
                    }

                    if !item.localAttachments.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("待上传附件（\(item.localAttachments.count)）")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.textSecondary)
                            ForEach(item.localAttachments) { att in
                                HStack(spacing: 8) {
                                    Image(systemName: "paperclip")
                                        .foregroundStyle(Theme.link)
                                    Text(att.filename)
                                        .font(.system(size: 13))
                                    Spacer()
                                    Text(AimoDateFormat.fileSize(att.size))
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                .padding(10)
                                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
                .frame(maxWidth: 680, alignment: .leading)
                .padding(.horizontal, 30)
                .padding(.top, 12)
                .padding(.bottom, 36)
            }
            .background(Theme.surface)
        }
        .background(Theme.surface)
    }
}

/// Isolated detail reader observing `DetailStore` directly so async backlinks/related updates
/// never trigger SwiftUI re-renders in the sidebar or memo feed.
private struct MemoDetailReaderView: View {
    let app: AppCoordinator
    @ObservedObject var detail: DetailStore
    let onRequestDelete: (Memo) -> Void

    var body: some View {
        if let memo = detail.memo {
            VStack(spacing: 0) {
                // Editorial Top Toolbar
                HStack(spacing: 7) {
                    Text(AimoDateFormat.fullStamp(memo.createdAt))
                        .font(.system(size: 12.5).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if memo.updatedAt != memo.createdAt {
                        Text("· 更新于 \(AimoDateFormat.relativeOrShort(memo.updatedAt))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.textTertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 6)

                    Button {
                        Task { await app.setMemoPublic(memo, isPublic: !(memo.isPublic ?? false)) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: memo.isPublic == true ? "globe" : "lock")
                                .font(.system(size: 11))
                            Text(memo.isPublic == true ? "公开" : "私有")
                                .font(.system(size: 12))
                        }
                        .foregroundStyle(memo.isPublic == true ? Theme.link : Theme.textTertiary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(memo.isPublic == true ? Theme.accentSoft : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(memo.isPublic == true ? "点击改为私有" : "点击设为公开")

                    AimoIconButton(
                        systemName: "link",
                        helpText: memo.isPublic == true ? "复制公开分享链接" : "设为公开并复制分享链接",
                        tint: memo.isPublic == true ? Theme.link : Theme.textSecondary,
                        size: 30,
                        iconSize: 13.5
                    ) {
                        app.copyShareLink(for: memo)
                    }

                    AimoIconButton(systemName: "quote.bubble", helpText: "引用到新笔记", size: 30, iconSize: 14) {
                        app.editorTarget = EditorTarget(mode: .create, quotedMemo: memo)
                    }

                    Button("编辑") {
                        app.openEditorForMemo(memo)
                    }
                    .buttonStyle(AimoTintedButtonStyle())
                    .help("编辑笔记 (⌘E)")

                    Menu {
                        Button(memo.isPublic == true ? "复制公开分享链接" : "设为公开并复制链接") {
                            app.copyShareLink(for: memo)
                        }
                        Button(memo.isPublic == true ? "改为仅自己可见" : "设为公开笔记") {
                            Task { await app.setMemoPublic(memo, isPublic: !(memo.isPublic ?? false)) }
                        }
                        Divider()
                        Button("复制正文") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(memo.content, forType: .string)
                            app.showToast("已复制正文", style: .success)
                        }
                        Button("导出 Markdown") {
                            app.exportMarkdown(for: [memo])
                        }
                        Button("加入组合写作") {
                            app.isSelectingForCompose = true
                            if !app.selectedComposeIds.contains(memo.memoId) {
                                app.selectedComposeIds.append(memo.memoId)
                            }
                        }
                        Divider()
                        Button("移至回收站", role: .destructive) {
                            onRequestDelete(memo)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 30, height: 30)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .padding(.horizontal, 24)
                .frame(height: Theme.headerHeight)
                .background(Theme.surface)

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 18) {
                        let catName = memo.categoryId.flatMap { app.categoryNameById[$0] }
                        let hasTags = (memo.tags?.isEmpty == false)
                        if catName != nil || hasTags || memo.location?.displayLabel != nil {
                            HStack(spacing: 10) {
                                if let catName {
                                    Text(catName)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.textSecondary)
                                }
                                if let tags = memo.tags, !tags.isEmpty {
                                    ForEach(tags) { tag in
                                        Button {
                                            app.activeSection = .home
                                            if !app.filter.tagNames.contains(tag.name) {
                                                app.filter.tagNames.append(tag.name)
                                                app.scheduleReloadFeed()
                                            }
                                        } label: {
                                            Text("#\(tag.name)")
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(Theme.link)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                if let loc = memo.location?.displayLabel {
                                    Label(loc, systemImage: "mappin.and.ellipse")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                            }
                        }

                        // Generous Editorial Body (clickable checklists enabled)
                        if !memo.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            MarkdownTextView(
                                markdown: memo.content,
                                fontSize: 15.5,
                                lineSpacing: 6.5,
                                onTagTap: { tag in
                                    app.activeSection = .home
                                    if !app.filter.tagNames.contains(tag) {
                                        app.filter.tagNames.append(tag)
                                        app.scheduleReloadFeed()
                                    }
                                },
                                onToggleChecklist: { idx in
                                    Task { await app.toggleChecklist(in: memo, index: idx) }
                                }
                            )
                        }

                        // Attachments (inline audio + visual/doc strip)
                        if let attachments = memo.attachments, !attachments.isEmpty {
                            let audioAtts = attachments.filter(\.isAudio)
                            let nonAudioIndexed = attachments.enumerated().filter { !$0.element.isAudio }

                            VStack(alignment: .leading, spacing: 10) {
                                Text("附件")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)

                                if !audioAtts.isEmpty {
                                    VStack(alignment: .leading, spacing: 8) {
                                        ForEach(audioAtts) { att in
                                            AudioAttachmentRow(
                                                attachment: att,
                                                api: app.currentAPI,
                                                mediaCache: app.mediaCache,
                                                compact: false
                                            )
                                        }
                                    }
                                }

                                if !nonAudioIndexed.isEmpty {
                                    AttachmentThumbStrip(
                                        attachments: nonAudioIndexed.map(\.element),
                                        api: app.currentAPI,
                                        mediaCache: app.mediaCache,
                                        onTap: { localIdx in
                                            let originalIdx = nonAudioIndexed[localIdx].offset
                                            app.openPreview(attachments: attachments, index: originalIdx)
                                        }
                                    )
                                }
                            }
                            .padding(.top, 4)
                        }

                        // Source Link
                        if let source = memo.source, !source.isEmpty, let url = URL(string: source) {
                            HStack(spacing: 6) {
                                Image(systemName: "safari")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textTertiary)
                                Link(source, destination: url)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.link)
                                    .lineLimit(1)
                            }
                            .padding(.top, 2)
                        }

                        // Related / Backlinks Cards
                        if let relations = memo.relations, !relations.isEmpty {
                            relationSection(title: "引用的笔记", items: relations)
                        }
                        if !detail.backlinks.isEmpty {
                            relationSection(title: "反向链接", items: detail.backlinks)
                        }
                        if !detail.relatedMemos.isEmpty {
                            relationSection(title: "相关笔记", items: Array(detail.relatedMemos.prefix(5)))
                        }
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 30)
                    .padding(.top, 8)
                    .padding(.bottom, 36)
                }
                .background(Theme.surface)
            }
            .background(Theme.surface)
        } else {
            VStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Theme.accentSoft)
                        .frame(width: 60, height: 60)
                    Image(systemName: "doc.richtext")
                        .font(.system(size: 24))
                        .foregroundStyle(Theme.link)
                }
                Text("选择一条笔记阅读，或直接拖入图片开始记录")
                    .font(.system(size: 14.5, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Button {
                    app.editorTarget = EditorTarget(mode: .create)
                } label: {
                    Label("写笔记", systemImage: "pencil.line")
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: false, pill: true))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
        }
    }

    private func relationSection(title: String, items: [Memo]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .padding(.top, 12)

            ForEach(items) { item in
                Button {
                    app.selectMemo(item.memoId)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.plainSummary)
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textPrimary)
                            .lineSpacing(3.5)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(AimoDateFormat.fullStamp(item.createdAt))
                            .font(.system(size: 11.5).monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
