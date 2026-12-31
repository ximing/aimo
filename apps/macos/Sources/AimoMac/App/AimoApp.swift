import AppKit
import Carbon
import Network
import SwiftUI

/// System-wide global hotkey registrar using Carbon HIToolbox (`⌃⌥⌘N` for Quick Capture).
@MainActor
final class GlobalHotKeyManager {
    private static let signature: OSType = 0x41494D4F // 'AIMO'
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    func registerQuickCapture(handler: @escaping () -> Void) {
        unregister()
        self.onTrigger = handler

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let userData = Unmanaged.passUnretained(self).toOpaque()
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var hotKeyID = EventHotKeyID()
                let err = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                guard err == noErr, hotKeyID.signature == GlobalHotKeyManager.signature, hotKeyID.id == 1 else {
                    return OSStatus(eventNotHandledErr)
                }
                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onTrigger?()
                }
                return noErr
            },
            1,
            &eventType,
            userData,
            &handlerRef
        )
        guard installStatus == noErr else { return }

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: 1)
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_N), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
            self.handlerRef = nil
        }
        onTrigger = nil
    }
}

@main
@MainActor
final class AimoAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    let coordinator = AppCoordinator()
    private var mainWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private lazy var widgetController = DesktopWidgetController(app: coordinator)
    private let globalHotKey = GlobalHotKeyManager()
    private let pathMonitor = NWPathMonitor()
    private var tickTimer: Timer?
    private var keyDownMonitor: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = AimoAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) {
            app.run()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let appleEvent = NSAppleEventManager.shared().currentAppleEvent
        let launchedAtLogin = appleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
            == keyAELaunchedAsLogInItem
        let backgroundFlag = CommandLine.arguments.contains("--background")

        NSApp.setActivationPolicy(.regular)
        NSApp.servicesProvider = self
        NSUpdateDynamicServices()
        applyAppearance(coordinator.appearance)
        installMainMenu()

        coordinator.onAppearanceChanged = { [weak self] mode in
            self?.applyAppearance(mode)
        }
        coordinator.onWidgetVisibilityChanged = { [weak self] visible in
            self?.widgetController.setVisible(visible)
        }
        coordinator.onMenuBarVisibilityChanged = { [weak self] visible in
            self?.updateMenuBarItem(visible: visible)
        }
        coordinator.onOpenMainWindow = { [weak self] section, memoId in
            self?.presentMainWindow(section: section, memoId: memoId)
        }
        coordinator.onOpenSettings = { [weak self] in
            self?.openSettingsWindow()
        }
        coordinator.onStatusSummaryChanged = { [weak self] in
            self?.refreshStatusIconBadge()
        }

        coordinator.restoreSessionOnLaunch()
        widgetController.setVisible(coordinator.showDesktopWidget)
        updateMenuBarItem(visible: coordinator.showMenuBarIcon)

        globalHotKey.registerQuickCapture { [weak self] in
            self?.triggerGlobalQuickCapture()
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(self, selector: #selector(handleWillSleep), name: NSWorkspace.willSleepNotification, object: nil)
        wsCenter.addObserver(self, selector: #selector(handleDidWake), name: NSWorkspace.didWakeNotification, object: nil)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let isOnline = (path.status == .satisfied)
            Task { @MainActor in
                guard let self, self.coordinator.online != isOnline else { return }
                self.coordinator.online = isOnline
                if isOnline {
                    self.coordinator.handleWakeOrReconnect()
                }
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "plus.aimo.notes.mac.network"))

        tickTimer = Timer.scheduledTimer(
            timeInterval: 15,
            target: self,
            selector: #selector(handleTick),
            userInfo: nil,
            repeats: true
        )
        tickTimer?.tolerance = 3

        keyDownMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }

        let quietStart = (launchedAtLogin || backgroundFlag) && (coordinator.showDesktopWidget || coordinator.showMenuBarIcon) && coordinator.isAuthenticated
        if !quietStart {
            presentMainWindow(section: .home, memoId: nil)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        presentMainWindow(section: coordinator.activeSection, memoId: nil)
        return false
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if AimoProtocol.extractOidcCode(from: url) != nil {
                presentMainWindow(section: .home, memoId: nil)
                coordinator.handleIncomingOidcURL(url)
                return
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = keyDownMonitor {
            NSEvent.removeMonitor(monitor)
            keyDownMonitor = nil
        }
        globalHotKey.unregister()
        pathMonitor.cancel()
        tickTimer?.invalidate()
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard event.keyCode == 126 || event.keyCode == 125 else { return event }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard mods.isEmpty else { return event }
        guard let mainWindow,
              NSApp.keyWindow === mainWindow,
              mainWindow.attachedSheet == nil,
              !(mainWindow.firstResponder is NSTextView),
              coordinator.isAuthenticated,
              coordinator.activeSection == .home,
              coordinator.editorTarget == nil
        else {
            return event
        }
        coordinator.selectAdjacentMemo(delta: event.keyCode == 126 ? -1 : 1)
        return nil
    }

    // MARK: - Menu Bar Status Item

    private func updateMenuBarItem(visible: Bool) {
        if visible {
            guard statusItem == nil else { return }
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = item.button {
                let img = NSImage(systemSymbolName: "note.text", accessibilityDescription: "AIMO")
                img?.isTemplate = true
                button.image = img
                button.toolTip = "AIMO（全局速记 ⌃⌥⌘N）"
            }
            let menu = NSMenu()
            menu.delegate = self
            item.menu = menu
            statusItem = item
            refreshStatusIconBadge()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func refreshStatusIconBadge() {
        guard let button = statusItem?.button else { return }
        let pending = coordinator.syncEngine.activeCount
        if pending > 0 {
            button.title = " \(pending)"
        } else {
            button.title = ""
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if coordinator.isAuthenticated {
            let quickItem = NSMenuItem(title: "快速记录 (⌃⌥⌘N)", action: #selector(menuQuickNote), keyEquivalent: "")
            quickItem.target = self
            menu.addItem(quickItem)

            let newMemo = NSMenuItem(title: "新建笔记", action: #selector(menuNewMemo), keyEquivalent: "")
            newMemo.target = self
            menu.addItem(newMemo)

            menu.addItem(.separator())

            let mainItem = NSMenuItem(title: "打开主窗口", action: #selector(menuShowMain), keyEquivalent: "")
            mainItem.target = self
            menu.addItem(mainItem)

            if coordinator.reviewTotalDue > 0 {
                let reviewItem = NSMenuItem(
                    title: "间隔复习（待复习 \(coordinator.reviewTotalDue) 张）",
                    action: #selector(menuShowReview),
                    keyEquivalent: ""
                )
                reviewItem.target = self
                menu.addItem(reviewItem)
            }

            if coordinator.syncEngine.activeCount > 0 {
                let pendingItem = NSMenuItem(
                    title: "待同步队列（\(coordinator.syncEngine.activeCount) 条）",
                    action: #selector(menuShowPending),
                    keyEquivalent: ""
                )
                pendingItem.target = self
                menu.addItem(pendingItem)
            }
        } else {
            let loginItem = NSMenuItem(title: "打开 AIMO 登录", action: #selector(menuShowMain), keyEquivalent: "")
            loginItem.target = self
            menu.addItem(loginItem)
        }

        menu.addItem(.separator())

        let widgetTitle = coordinator.showDesktopWidget ? "隐藏桌面小组件" : "显示桌面小组件"
        let widgetItem = NSMenuItem(title: widgetTitle, action: #selector(menuToggleWidget), keyEquivalent: "")
        widgetItem.target = self
        menu.addItem(widgetItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(menuOpenSettings), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出 AIMO", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        menu.addItem(quitItem)
    }

    private func triggerGlobalQuickCapture() {
        if coordinator.isAuthenticated {
            widgetController.focusQuickCompose()
        } else {
            presentMainWindow(section: .home, memoId: nil)
        }
    }

    // MARK: - macOS System Right-Click Services ("发送到 AIMO")

    @objc func sendSelectionToAimo(
        _ pboard: NSPasteboard,
        userData: String,
        error: AutoreleasingUnsafeMutablePointer<NSString>
    ) {
        let text = pboard.string(forType: .string)
        var urls: [URL] = []
        if let fileURLs = pboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] {
            urls = fileURLs.filter(\.isFileURL)
        }
        var media: [DroppedMediaPayload] = []
        if urls.isEmpty {
            if let png = pboard.data(forType: .png) {
                media.append(DroppedMediaPayload(
                    data: png,
                    filename: "service-\(Int(Date().timeIntervalSince1970)).png",
                    mimeType: "image/png"
                ))
            } else if let tiff = pboard.data(forType: .tiff),
                      let rep = NSBitmapImageRep(data: tiff),
                      let png = rep.representation(using: .png, properties: [:]) {
                media.append(DroppedMediaPayload(
                    data: png,
                    filename: "service-\(Int(Date().timeIntervalSince1970)).png",
                    mimeType: "image/png"
                ))
            }
        }
        presentMainWindow(section: .home, memoId: nil)
        if coordinator.isAuthenticated {
            coordinator.handleSystemServiceCapture(text: text, fileURLs: urls, imagePayloads: media)
        }
    }

    // MARK: - Window Lifecycle (Release idle SwiftUI main window for low resident memory)

    func presentMainWindow(section: AppSection, memoId: String?) {
        coordinator.activeSection = section
        if let memoId {
            coordinator.selectMemo(memoId)
        }
        if mainWindow == nil {
            let hosting = NSHostingController(rootView: RootView(app: coordinator))
            let window = NSWindow(contentViewController: hosting)
            window.title = "AIMO"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.contentMinSize = NSSize(width: 920, height: 600)
            window.setContentSize(NSSize(width: 1220, height: 800))
            window.center()
            window.setFrameAutosaveName("AimoNativeMainWindow")
            window.delegate = self
            mainWindow = window
            coordinator.oidcAuthenticator.anchorWindow = window
        }
        let wasVisible = coordinator.windowVisible
        coordinator.windowVisible = true
        if !wasVisible {
            coordinator.refreshIfStaleOnWindowReopen()
        }
        NSApp.unhide(nil)
        mainWindow?.deminiaturize(nil)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow && coordinator.hasUnsavedMainWork {
            sender.orderOut(nil)
            coordinator.windowVisible = false
            return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow else { return }
        if closed === mainWindow {
            coordinator.windowVisible = false
            coordinator.oidcAuthenticator.anchorWindow = nil
            mainWindow = nil
            coordinator.trimMemoryForClosedMainWindow()
        } else if closed === settingsWindow {
            settingsWindow = nil
        }
    }

    func openSettingsWindow() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(app: coordinator))
            let window = NSWindow(contentViewController: host)
            window.title = "AIMO 设置"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            window.delegate = self
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyAppearance(_ mode: AppearanceMode) {
        NSApp.appearance = mode.nsAppearance
    }

    // MARK: - Event Handlers

    @objc private func handleTick() { coordinator.tick() }
    @objc private func handleWillSleep() { coordinator.asleep = true }
    @objc private func handleDidWake() {
        coordinator.asleep = false
        widgetController.reposition()
        coordinator.handleWakeOrReconnect()
    }
    @objc private func handleScreenChange() { widgetController.reposition() }

    // MARK: - Menu Actions

    @objc private func menuNewMemo() {
        presentMainWindow(section: .home, memoId: nil)
        if coordinator.isAuthenticated {
            coordinator.editorTarget = EditorTarget(mode: .create)
        }
    }
    @objc private func menuFocusSearch() {
        presentMainWindow(section: .home, memoId: nil)
        if coordinator.isAuthenticated {
            coordinator.focusSearchSubject.send()
        }
    }
    @objc private func menuEditSelected() {
        if coordinator.isAuthenticated {
            presentMainWindow(section: .home, memoId: nil)
            coordinator.editCurrentSelection()
        }
    }
    @objc private func menuShowMain() { presentMainWindow(section: coordinator.activeSection, memoId: nil) }
    @objc private func menuShowHome() { presentMainWindow(section: .home, memoId: nil) }
    @objc private func menuShowReview() {
        presentMainWindow(section: .review, memoId: nil)
        if coordinator.isAuthenticated { Task { await coordinator.loadDueReviewCards() } }
    }
    @objc private func menuShowPending() { presentMainWindow(section: .pending, memoId: nil) }
    @objc private func menuShowTrash() {
        presentMainWindow(section: .trash, memoId: nil)
        if coordinator.isAuthenticated { Task { await coordinator.loadTrash(page: 1) } }
    }
    @objc private func menuToggleWidget() { coordinator.showDesktopWidget.toggle() }
    @objc private func menuQuickNote() { triggerGlobalQuickCapture() }
    @objc private func menuRefresh() {
        guard coordinator.isAuthenticated else { return }
        Task {
            await coordinator.reloadFeed()
            await coordinator.refreshInsights()
            await coordinator.syncEngine.syncQueued()
        }
    }
    @objc private func menuOpenSettings() { openSettingsWindow() }
    @objc private func menuOpenGitHub() {
        if let url = URL(string: "https://github.com/ximing/aimo") {
            NSWorkspace.shared.open(url)
        }
    }

    private func installMainMenu() {
        let bar = NSMenu()
        func addSubmenu(_ title: String, _ build: (NSMenu) -> Void) {
            let root = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            build(submenu)
            root.submenu = submenu
            bar.addItem(root)
        }

        addSubmenu("AIMO") { m in
            m.addItem(withTitle: "关于 AIMO", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "设置…", action: #selector(menuOpenSettings), keyEquivalent: ",")
            m.addItem(.separator())
            m.addItem(withTitle: "隐藏 AIMO", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            let hideOthers = m.addItem(withTitle: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            hideOthers.keyEquivalentModifierMask = [.command, .option]
            m.addItem(withTitle: "显示全部", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "退出 AIMO", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        }

        addSubmenu("文件") { m in
            m.addItem(withTitle: "新建笔记", action: #selector(menuNewMemo), keyEquivalent: "n")
            let quick = m.addItem(withTitle: "桌面快速记录", action: #selector(menuQuickNote), keyEquivalent: "n")
            quick.keyEquivalentModifierMask = [.command, .option]
            m.addItem(.separator())
            m.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        }

        addSubmenu("编辑") { m in
            m.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
            let redo = m.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "z")
            redo.keyEquivalentModifierMask = [.command, .shift]
            m.addItem(.separator())
            m.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            m.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            m.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            m.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            m.addItem(.separator())
            m.addItem(withTitle: "搜索笔记", action: #selector(menuFocusSearch), keyEquivalent: "f")
            m.addItem(withTitle: "编辑当前笔记", action: #selector(menuEditSelected), keyEquivalent: "e")
        }

        addSubmenu("视图") { m in
            m.addItem(withTitle: "全部笔记", action: #selector(menuShowHome), keyEquivalent: "1")
            m.addItem(withTitle: "间隔复习", action: #selector(menuShowReview), keyEquivalent: "2")
            m.addItem(withTitle: "待同步队列", action: #selector(menuShowPending), keyEquivalent: "3")
            m.addItem(withTitle: "回收站", action: #selector(menuShowTrash), keyEquivalent: "4")
            m.addItem(.separator())
            m.addItem(withTitle: "刷新", action: #selector(menuRefresh), keyEquivalent: "r")
        }

        addSubmenu("窗口") { m in
            m.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            m.addItem(withTitle: "缩放", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
            m.addItem(.separator())
            m.addItem(withTitle: "打开主窗口", action: #selector(menuShowMain), keyEquivalent: "0")
            let card = m.addItem(withTitle: "显示或隐藏桌面小组件", action: #selector(menuToggleWidget), keyEquivalent: "w")
            card.keyEquivalentModifierMask = [.command, .option]
        }

        addSubmenu("帮助") { m in
            m.addItem(withTitle: "访问 GitHub", action: #selector(menuOpenGitHub), keyEquivalent: "")
        }

        NSApp.mainMenu = bar
    }
}
