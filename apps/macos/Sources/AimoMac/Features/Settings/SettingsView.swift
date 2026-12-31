import AppKit
import SwiftUI

struct SettingsView: View {
    @ObservedObject var app: AppCoordinator
    @State private var selectedTab: SettingsTab = .general
    @State private var nicknameInput: String = ""
    @State private var cacheSizeBytes: Int64 = 0
    @State private var launchAtLogin: Bool = false
    @State private var isCheckingUpdate: Bool = false
    @State private var updateInfo: ReleaseUpdateInfo?
    @State private var updateError: String?

    enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "常规"
        case account = "账号"
        case shortcuts = "快捷键与关于"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Segmented Header
            HStack(spacing: 6) {
                ForEach(SettingsTab.allCases) { tab in
                    Button {
                        selectedTab = tab
                    } label: {
                        Text(tab.rawValue)
                            .font(.system(size: 13, weight: selectedTab == tab ? .semibold : .medium))
                            .foregroundStyle(selectedTab == tab ? Theme.textPrimary : Theme.textSecondary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6.5)
                            .background(
                                selectedTab == tab ? Theme.surface : .clear,
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .shadow(color: selectedTab == tab ? Theme.cardShadow : .clear, radius: 4, y: 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .padding(.top, 16)
            .padding(.bottom, 14)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 14) {
                    switch selectedTab {
                    case .general: generalContent
                    case .account: accountContent
                    case .shortcuts: shortcutsContent
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .frame(width: 520, height: 548)
        .background(Theme.canvas)
        .task {
            nicknameInput = app.session?.user.nickname ?? ""
            launchAtLogin = app.launchAtLoginEnabled
            cacheSizeBytes = await app.mediaCache.currentDiskUsageBytes()
        }
    }

    private var generalContent: some View {
        VStack(spacing: 14) {
            settingsCard(title: "外观") {
                HStack(spacing: 8) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Button {
                            app.appearance = mode
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: mode.iconName)
                                    .font(.system(size: 12.5))
                                Text(mode.label)
                                    .font(.system(size: 13, weight: app.appearance == mode ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .foregroundStyle(app.appearance == mode ? Theme.link : Theme.textSecondary)
                            .background(
                                app.appearance == mode ? Theme.accentSoft : Theme.subtleSurface,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            settingsCard(title: "桌面常驻与菜单栏") {
                VStack(spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("在顶部菜单栏显示 AIMO 图标")
                                .font(.system(size: 13.5, weight: .medium))
                            Text("关闭主窗口后可从菜单栏一键速记、查看待同步与复习数")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Toggle("", isOn: $app.showMenuBarIcon)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                    }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("显示桌面常驻小组件")
                                .font(.system(size: 13.5, weight: .medium))
                            Text("快捷键 ⌥⌘W 切换，关闭空闲主窗时保留常驻")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Toggle("", isOn: $app.showDesktopWidget)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                    }

                    Divider()

                    HStack {
                        Text("登录 macOS 时自动启动 AIMO")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Toggle("", isOn: $launchAtLogin)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                            .onChange(of: launchAtLogin) { _, val in app.setLaunchAtLogin(val) }
                    }
                }
            }

            settingsCard(title: "识字与缓存") {
                VStack(spacing: 12) {
                    HStack {
                        Text("优先使用本机 Vision 离线识字（免费）")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Toggle("", isOn: $app.preferLocalOCR)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                    }

                    Divider()

                    HStack {
                        Text("媒体附件磁盘缓存")
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        Text(AimoDateFormat.fileSize(cacheSizeBytes))
                            .font(.system(size: 12.5).monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)
                        Button("清理") {
                            Task {
                                await app.mediaCache.clearAll()
                                cacheSizeBytes = await app.mediaCache.currentDiskUsageBytes()
                                app.showToast("已清理媒体缓存", style: .success)
                            }
                        }
                        .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                    }
                }
            }
        }
    }

    private var accountContent: some View {
        VStack(spacing: 14) {
            if let session = app.session {
                settingsCard(title: "当前账号") {
                    VStack(spacing: 10) {
                        infoRow("用户 ID", session.user.uid)
                        if let email = session.user.email, !email.isEmpty {
                            Divider()
                            infoRow("邮箱", email)
                        }
                        Divider()
                        infoRow("服务地址", session.origin)
                        Divider()
                        HStack(spacing: 8) {
                            TextField("昵称", text: $nicknameInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            Button("更新昵称") {
                                Task { await app.updateNickname(nicknameInput) }
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                        }
                    }
                }

                settingsCard(title: "同步状态") {
                    VStack(spacing: 12) {
                        infoRow("网络状态", app.online ? "在线" : "离线")
                        Divider()
                        infoRow("待同步队列", "\(app.syncEngine.activeCount) 条")
                        Divider()
                        HStack {
                            Button("立即同步队列") {
                                Task { await app.syncEngine.syncQueued() }
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                            .disabled(app.syncEngine.activeCount == 0 || app.syncEngine.isSyncing)

                            Spacer()

                            Button("退出登录") {
                                Task { await app.signOut() }
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.danger)
                        }
                    }
                }
            } else {
                settingsCard(title: "账号") {
                    HStack {
                        Text("尚未登录 AIMO 账号")
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("去登录") {
                            app.onOpenMainWindow?(.home, nil)
                        }
                        .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                    }
                }
            }
        }
    }

    private var shortcutsContent: some View {
        VStack(spacing: 14) {
            settingsCard(title: "常用快捷键") {
                VStack(spacing: 8) {
                    infoRow("全局桌面快速记录（任意应用可用）", "⌃⌥⌘N")
                    Divider()
                    infoRow("新建笔记", "⌘N")
                    Divider()
                    infoRow("保存编辑 / 桌面速记提交", "⌘↵")
                    Divider()
                    infoRow("聚焦搜索框", "⌘F")
                    Divider()
                    infoRow("编辑当前选中笔记", "⌘E")
                    Divider()
                    infoRow("上下切换笔记列表", "↑ / ↓")
                    Divider()
                    infoRow("打开主窗口", "⌘0")
                    Divider()
                    infoRow("显示 / 隐藏桌面小组件", "⌥⌘W")
                    Divider()
                    infoRow("切换笔记 / 复习 / 待同步 / 回收站", "⌘1 / ⌘2 / ⌘3 / ⌘4")
                    Divider()
                    infoRow("刷新当前视图", "⌘R")
                    Divider()
                    infoRow("拖入图片或文件至主窗口", "快速建笔记 / 附加附件")
                    Divider()
                    infoRow("任意应用右键 → 服务", "「发送到 AIMO」")
                }
            }

            settingsCard(title: "关于与更新") {
                VStack(spacing: 10) {
                    infoRow("客户端", "AIMO Native for macOS (SwiftUI + AppKit)")
                    Divider()
                    infoRow("当前版本", UpdateChecker.currentAppVersion)
                    Divider()
                    infoRow("Bundle ID", "plus.aimo.notes.mac")
                    Divider()
                    HStack(spacing: 10) {
                        if let info = updateInfo {
                            if info.hasUpdate {
                                Text("发现新版本 v\(info.latestVersion)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(Theme.link)
                                Spacer()
                                Button("前往下载") {
                                    NSWorkspace.shared.open(info.downloadURL)
                                }
                                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                            } else {
                                Text("已是最新版本（v\(info.latestVersion)）")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.textSecondary)
                                Spacer()
                            }
                        } else if let updateError {
                            Text(updateError)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.warning)
                                .lineLimit(1)
                            Spacer()
                        } else {
                            Text("点击从 GitHub Releases 检查原生端新版")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textTertiary)
                            Spacer()
                        }

                        Button {
                            Task { await checkUpdates() }
                        } label: {
                            HStack(spacing: 5) {
                                if isCheckingUpdate { ProgressView().controlSize(.mini) }
                                Text(isCheckingUpdate ? "检查中…" : "检查更新")
                            }
                        }
                        .buttonStyle(AimoTintedButtonStyle())
                        .disabled(isCheckingUpdate)
                    }
                }
            }
        }
    }

    private func checkUpdates() async {
        isCheckingUpdate = true
        updateError = nil
        defer { isCheckingUpdate = false }
        do {
            updateInfo = try await UpdateChecker.checkForUpdates()
        } catch {
            updateError = error.localizedDescription
        }
    }

    private func settingsCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.textTertiary)
                .padding(.leading, 4)
            content()
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        }
    }

    private func infoRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textPrimary)
            Spacer()
            Text(value)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.textSecondary)
        }
    }
}
