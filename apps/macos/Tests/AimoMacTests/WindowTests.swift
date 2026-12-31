import AppKit
import SwiftUI
import XCTest
@testable import AimoMac

private final class OfflinePreviewProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}

@MainActor
final class WindowTests: XCTestCase {
    private func demoCoordinator(authenticated: Bool = true) -> AppCoordinator {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [OfflinePreviewProtocol.self]
        let session = URLSession(configuration: cfg)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aimo-preview-\(UUID().uuidString)", isDirectory: true)
        let app = AppCoordinator(transport: session, baseStorageDirectory: tempDir, persistPreferences: false)

        guard authenticated else { return app }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        app.activateSession(
            StoredSession(
                origin: "https://aimo.plus",
                token: "preview-token",
                user: UserInfo(uid: "demo-uid", email: "demo@example.com", nickname: "示例用户")
            ),
            persistToKeychain: false
        )

        let cat1 = Category(categoryId: "cat-1", uid: "demo-uid", name: "产品思考", color: nil, createdAt: nowMs, updatedAt: nowMs)
        let cat2 = Category(categoryId: "cat-2", uid: "demo-uid", name: "读书摘录", color: nil, createdAt: nowMs, updatedAt: nowMs)
        app.categories = [cat1, cat2]
        app.tags = [
            Tag(tagId: "t1", name: "SwiftUI", color: nil, usageCount: 12),
            Tag(tagId: "t2", name: "架构", color: nil, usageCount: 8),
            Tag(tagId: "t3", name: "卡片笔记", color: nil, usageCount: 6),
        ]

        let m1 = Memo(
            memoId: "m-1", uid: "demo-uid",
            content: "## 原生桌面端低占用设计\n关闭空闲主窗口后释放 SwiftUI 视图树，仅保留 AppKit `NSPanel` 桌面小组件常驻。\n\n- [x] 统一账号 OIDC PKCE 登录\n- [x] 本地原子缓存与 409 乐观锁保护\n- [ ] 本机 Vision 离线识字验收",
            type: "text", categoryId: "cat-1",
            attachments: [
                Attachment(
                    attachmentId: "a-audio-1", filename: "voice-memo.m4a",
                    url: "https://example.com/voice-memo.m4a", type: "audio/mp4", size: 128_000, createdAt: nowMs,
                    properties: MediaProperties(duration: 38, transcript: "今天完成了原生 macOS 行内音频播放与语音转写功能。")
                ),
                Attachment(attachmentId: "a1", filename: "architecture.pdf", url: "https://example.com/a1.pdf", type: "application/pdf", size: 428_000, createdAt: nowMs),
            ],
            tags: [app.tags[0], app.tags[1]],
            isPublic: false,
            createdAt: nowMs - 1_200_000,
            updatedAt: nowMs - 600_000
        )
        let m2 = Memo(
            memoId: "m-2", uid: "demo-uid",
            content: "好的笔记工具不是让你花更多时间整理文件夹，而是让你在 3 秒内记录想法，并在合适的一天重新遇见它。",
            type: "text", categoryId: "cat-2",
            attachments: nil,
            tags: [app.tags[2]],
            isPublic: true,
            createdAt: nowMs - 86_400_000,
            updatedAt: nowMs - 86_400_000
        )
        app.memos = [m1, m2]
        app.pagination = Pagination(total: 2, page: 1, limit: 20, totalPages: 1)
        _ = try? app.syncEngine.enqueueCreate(
            content: "刚刚在地铁里想到的一条新想法，主列表里直接可见并带有待同步状态。",
            categoryId: "cat-1", tags: ["架构"], relationIds: [], isPublic: false
        )
        app.selectedMemoId = m1.memoId
        app.selectedMemoDetail = m1
        app.backlinks = [m2]

        let cal = Calendar(identifier: .gregorian)
        let today = cal.startOfDay(for: Date())
        let statsItems: [ActivityStatsItem] = (0..<84).compactMap { offset in
            guard let d = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let count = (offset * 7 + 3) % 6
            return ActivityStatsItem(date: AimoDateFormat.dayKey(d), count: count)
        }
        app.activityStats = ActivityStats(items: statsItems, startDate: statsItems.last?.date ?? "", endDate: statsItems.first?.date ?? "")
        app.onThisDay = OnThisDayResponse(
            items: [OnThisDayItem(memoId: m2.memoId, content: m2.content, createdAt: m2.createdAt, year: 2025)],
            total: 1, todayMonthDay: "12-31", dueCount: 3
        )
        app.recommendations = [m1]
        app.reviewTotalDue = 3
        app.srTotalCards = 42
        app.reviewCards = [
            SRCard(
                cardId: "c1", memoId: m2.memoId,
                memo: SRCardMemo(id: m2.memoId, title: "关于卡片笔记的本质", content: m2.content),
                easeFactor: 2.5, interval: 7, repetitions: 3, lapseCount: 0,
                nextReviewAt: "2026-12-31T08:00:00Z"
            )
        ]
        app.widgetSnapshot = WidgetSnapshot(
            dayKey: AimoDateFormat.dayKey(),
            uid: "demo-uid",
            dueCount: 3,
            cards: AppCoordinator.buildWidgetCards(onThisDay: app.onThisDay, recommendations: app.recommendations),
            updatedAt: nowMs
        )
        return app
    }

    func testOffscreenWindowRenderingAndOptionalPreviews() throws {
        let outDir = ProcessInfo.processInfo.environment["AIMO_PREVIEWS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let outDir {
            try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
        }

        // Always verify view construction & state setup (even in headless CI runners)
        let appLight = demoCoordinator(authenticated: true)
        let appDark = demoCoordinator(authenticated: true)
        let appReview = demoCoordinator(authenticated: true)
        appReview.activeSection = .review
        appReview.reviewFlipped = true
        let appAuth = demoCoordinator(authenticated: false)
        let appWidgetReview = demoCoordinator(authenticated: true)
        let appWidgetCompose = demoCoordinator(authenticated: true)
        appWidgetCompose.widgetComposeMode = true
        appWidgetCompose.widgetDraftText = "今天完成了 Aimo macOS 原生首期闭环，关闭主窗后仅保留桌面小组件常驻。"
        let appEditor = demoCoordinator(authenticated: true)
        if let first = appEditor.memos.first {
            appEditor.editorTarget = EditorTarget(mode: .edit(first))
        }
        let appEditorDark = demoCoordinator(authenticated: true)
        if let first = appEditorDark.memos.first {
            appEditorDark.editorTarget = EditorTarget(mode: .edit(first))
        }
        let appSettings = demoCoordinator(authenticated: true)
        let appTrash = demoCoordinator(authenticated: true)
        appTrash.activeSection = .trash
        appTrash.trashTotal = 1
        appTrash.trashMemos = [
            Memo(
                memoId: "m-trash-1", uid: "demo-uid",
                content: "这是一条刚删除的测试笔记，支持在回收站里一键恢复或彻底删除。",
                type: "text", categoryId: nil, attachments: nil, tags: nil, isPublic: false,
                createdAt: Int64(Date().timeIntervalSince1970 * 1000) - 3_600_000,
                updatedAt: Int64(Date().timeIntervalSince1970 * 1000) - 3_600_000,
                deletedAt: Int64(Date().timeIntervalSince1970 * 1000) - 60_000
            )
        ]

        // Verify view hierarchies instantiate cleanly
        _ = RootView(app: appLight)
        _ = RootView(app: appReview)
        _ = RootView(app: appAuth)
        _ = DesktopWidgetBodyView(app: appWidgetReview)
        _ = SettingsView(app: appSettings)
        _ = RootView(app: appTrash)

        // Skip WindowServer pixel rasterization on headless CI VMs unless AIMO_PREVIEWS is requested
        let hasWindowServer = (CGSessionCopyCurrentDictionary() != nil)
        let isHeadlessCI = (ProcessInfo.processInfo.environment["CI"] != nil && outDir == nil)
        guard hasWindowServer && !isHeadlessCI else {
            return
        }

        _ = NSApplication.shared
        try render(RootView(app: appLight), size: CGSize(width: 1180, height: 760), dark: false, to: outDir?.appendingPathComponent("home-light.png"))
        try render(RootView(app: appDark), size: CGSize(width: 1180, height: 760), dark: true, to: outDir?.appendingPathComponent("home-dark.png"))
        try render(RootView(app: appReview), size: CGSize(width: 1120, height: 720), dark: false, to: outDir?.appendingPathComponent("review-light.png"))
        try render(RootView(app: appAuth), size: CGSize(width: 900, height: 620), dark: false, to: outDir?.appendingPathComponent("auth-light.png"))
        try render(DesktopWidgetBodyView(app: appWidgetReview), size: WidgetPlacement.size, dark: false, to: outDir?.appendingPathComponent("widget-review-light.png"))
        try render(DesktopWidgetBodyView(app: appWidgetCompose), size: WidgetPlacement.size, dark: true, to: outDir?.appendingPathComponent("widget-compose-dark.png"))
        try render(RootView(app: appEditor), size: CGSize(width: 1220, height: 780), dark: false, to: outDir?.appendingPathComponent("editor-light.png"))
        try render(RootView(app: appEditorDark), size: CGSize(width: 1220, height: 780), dark: true, to: outDir?.appendingPathComponent("editor-dark.png"))
        try render(SettingsView(app: appSettings), size: CGSize(width: 520, height: 548), dark: false, to: outDir?.appendingPathComponent("settings-light.png"))
        try render(RootView(app: appTrash), size: CGSize(width: 1120, height: 720), dark: false, to: outDir?.appendingPathComponent("trash-light.png"))

        let now = Date()
        let weekAgo = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? now
        let calendarPreview = AimoCalendarRangePopover(
            initialStart: weekAgo,
            initialEnd: now,
            onApply: { _, _ in },
            onClear: {}
        )
        .background(Theme.surface)
        try render(calendarPreview, size: CGSize(width: 316, height: 376), dark: true, to: outDir?.appendingPathComponent("calendar-popover-dark.png"))
        try render(calendarPreview, size: CGSize(width: 316, height: 376), dark: false, to: outDir?.appendingPathComponent("calendar-popover-light.png"))

        let selectShowcase = HStack(alignment: .top, spacing: 14) {
            CategorySelectPopoverView(
                categories: appLight.categories,
                selectedCategoryId: "cat-1",
                onSelect: { _ in },
                onCreateCategory: { _ in nil }
            )
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

            SortFilterPopoverView(
                sortBy: .constant(.createdAt),
                sortOrder: .constant(.desc),
                hasActiveFilters: true,
                onChanged: {},
                onClearFilters: {}
            )
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .padding(16)
        .background(Theme.canvas)
        try render(selectShowcase, size: CGSize(width: 540, height: 270), dark: true, to: outDir?.appendingPathComponent("select-popovers-dark.png"))
    }

    private func render<V: View>(_ view: V, size: CGSize, dark: Bool, to fileURL: URL?) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
        host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        host.frame = CGRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: CGRect(origin: CGPoint(x: -4000, y: -4000), size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = host.appearance
        window.contentView = host
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.06))
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.04))

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            XCTFail("Failed to allocate bitmap rep for offscreen render")
            return
        }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            XCTFail("Failed to encode PNG")
            return
        }
        XCTAssertGreaterThan(png.count, 512)
        if let fileURL {
            try png.write(to: fileURL)
        }
        window.close()
    }
}
