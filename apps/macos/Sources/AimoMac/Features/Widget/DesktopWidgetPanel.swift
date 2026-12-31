import AppKit
import SwiftUI

enum WidgetPlacement {
    static let size = CGSize(width: 336, height: 296)
    static let defaultsKey = "aimo.widget.frame"

    static func resolveFrame(saved: String?, screens: [CGRect]) -> CGRect {
        let parts = (saved ?? "").split(separator: " ").compactMap { Double($0) }
        var result = CGRect(origin: .zero, size: size)
        let fallback = screens.first ?? CGRect(x: 0, y: 0, width: 1440, height: 900)

        if parts.count >= 4, parts.allSatisfy(\.isFinite) {
            result.origin = CGPoint(x: parts[0], y: parts[1])
            if let screen = screens.first(where: {
                let inter = $0.intersection(result)
                return inter.width >= 140 && inter.height >= 100
            }) {
                result.origin.x = min(max(screen.minX + 8, result.minX), max(screen.minX + 8, screen.maxX - size.width - 8))
                result.origin.y = min(max(screen.minY + 8, result.minY), max(screen.minY + 8, screen.maxY - size.height - 8))
                return result
            }
        }
        result.origin = CGPoint(
            x: max(fallback.minX + 20, fallback.maxX - size.width - 28),
            y: max(fallback.minY + 20, fallback.maxY - size.height - 28)
        )
        return result
    }

    static func encode(_ frame: CGRect) -> String {
        "\(Int(frame.minX.rounded())) \(Int(frame.minY.rounded())) \(Int(frame.width.rounded())) \(Int(frame.height.rounded()))"
    }
}

private final class AimoWidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class DesktopWidgetController: NSObject {
    private let app: AppCoordinator
    private let panel: AimoWidgetPanel
    private let hostingView: NSHostingView<DesktopWidgetBodyView>

    init(app: AppCoordinator) {
        self.app = app
        self.panel = AimoWidgetPanel(
            contentRect: CGRect(origin: .zero, size: WidgetPlacement.size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        self.hostingView = NSHostingView(rootView: DesktopWidgetBodyView(app: app, onMovePanel: nil, onResetPosition: nil))
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.animationBehavior = .none
        panel.isMovableByWindowBackground = false

        hostingView.rootView = DesktopWidgetBodyView(
            app: app,
            onMovePanel: { [weak self] delta in
                self?.movePanel(by: delta)
            },
            onResetPosition: { [weak self] in
                self?.resetToPrimaryScreen()
            }
        )
        hostingView.frame = CGRect(origin: .zero, size: WidgetPlacement.size)
        panel.contentView = hostingView
        reposition()
    }

    func setVisible(_ visible: Bool) {
        if visible {
            reposition()
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    func focusQuickCompose() {
        app.showDesktopWidget = true
        app.widgetComposeMode = true
        setVisible(true)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reposition() {
        let saved = UserDefaults.standard.string(forKey: WidgetPlacement.defaultsKey)
        let frame = WidgetPlacement.resolveFrame(saved: saved, screens: NSScreen.screens.map(\.visibleFrame))
        panel.setFrame(frame, display: true)
    }

    func resetToPrimaryScreen() {
        UserDefaults.standard.removeObject(forKey: WidgetPlacement.defaultsKey)
        reposition()
    }

    private func movePanel(by delta: CGSize) {
        var origin = panel.frame.origin
        origin.x += delta.width
        origin.y -= delta.height
        panel.setFrameOrigin(origin)
        UserDefaults.standard.set(WidgetPlacement.encode(panel.frame), forKey: WidgetPlacement.defaultsKey)
    }
}

struct DesktopWidgetBodyView: View {
    let app: AppCoordinator
    @ObservedObject private var widget: WidgetStore
    var onMovePanel: ((CGSize) -> Void)?
    var onResetPosition: (() -> Void)?

    @State private var lastDragTranslation: CGSize = .zero

    init(
        app: AppCoordinator,
        onMovePanel: ((CGSize) -> Void)? = nil,
        onResetPosition: (() -> Void)? = nil
    ) {
        self.app = app
        self._widget = ObservedObject(wrappedValue: app.widget)
        self.onMovePanel = onMovePanel
        self.onResetPosition = onResetPosition
    }

    private var cards: [WidgetReviewCard] {
        widget.snapshot?.cards ?? []
    }

    private var currentCard: WidgetReviewCard? {
        guard !cards.isEmpty else { return nil }
        let idx = max(0, min(widget.cardIndex, cards.count - 1))
        return cards[idx]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Draggable Header Bar
            HStack(spacing: 8) {
                BrandLogoMark(size: 19, cornerRadius: 5)
                Text("Aimo")
                    .font(.system(size: 13.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)

                if let due = widget.snapshot?.dueCount, due > 0, widget.isAuthenticated {
                    Button {
                        app.onOpenMainWindow?(.review, nil)
                    } label: {
                        Text("待复习 \(due)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .background(Theme.accent, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Spacer()

                if widget.isAuthenticated {
                    Button {
                        widget.composeMode.toggle()
                        widget.status = nil
                    } label: {
                        Image(systemName: widget.composeMode ? "book.pages" : "square.and.pencil")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Theme.link)
                            .frame(width: 26, height: 26)
                            .background(Theme.accentSoft, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(widget.composeMode ? "返回每日回顾" : "快速记录 (⌃⌥⌘N)")
                }

                Menu {
                    Button("打开主窗口 (⌘0)") { app.onOpenMainWindow?(.home, nil) }
                    if widget.isAuthenticated {
                        Button("刷新每日回顾") { Task { await app.refreshWidgetIfNeeded(force: true) } }
                        Button(widget.composeMode ? "切换到每日回顾" : "快速记录 (⌃⌥⌘N)") {
                            widget.composeMode.toggle()
                        }
                    }
                    Divider()
                    Button("移回主屏默认位置") { onResetPosition?() }
                    Button("隐藏桌面小组件 (⌥⌘W)") { app.showDesktopWidget = false }
                    Divider()
                    Button("退出 AIMO") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                LinearGradient(
                    colors: [Theme.accentSoft, Theme.accentSoft.opacity(0.45)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        let step = CGSize(
                            width: value.translation.width - lastDragTranslation.width,
                            height: value.translation.height - lastDragTranslation.height
                        )
                        lastDragTranslation = value.translation
                        onMovePanel?(step)
                    }
                    .onEnded { _ in
                        lastDragTranslation = .zero
                    }
            )

            // Body Content
            if !widget.isAuthenticated {
                unauthenticatedBody
            } else if widget.composeMode {
                composeBody
            } else {
                reviewBody
            }
        }
        .frame(width: WidgetPlacement.size.width, height: WidgetPlacement.size.height)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 1)
        )
    }

    private var unauthenticatedBody: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "lock.shield")
                .font(.system(size: 26))
                .foregroundStyle(Theme.textTertiary)
            Text("登录后开启每日回顾与桌面速记")
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.textSecondary)
            Button("打开 AIMO 登录") {
                app.onOpenMainWindow?(.home, nil)
            }
            .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
            Spacer()
        }
        .padding(16)
    }

    private var reviewBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let card = currentCard {
                HStack {
                    Text(card.badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.link)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Theme.accentSoft, in: Capsule())
                    Spacer()
                    Text(card.dateText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }

                Button {
                    app.openMemoFromExternal(memoId: card.memoId)
                } label: {
                    Text(card.snippet)
                        .font(.system(size: 13.5))
                        .foregroundStyle(Theme.textPrimary)
                        .lineSpacing(4.5)
                        .lineLimit(7)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .buttonStyle(.plain)
                .help("点击在主窗口查看完整原文")

                HStack(spacing: 8) {
                    if cards.count > 1 {
                        Button {
                            widget.cardIndex = (widget.cardIndex - 1 + cards.count) % cards.count
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textSecondary)

                        Text("\(widget.cardIndex + 1)/\(cards.count)")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Theme.textTertiary)

                        Button {
                            widget.cardIndex = (widget.cardIndex + 1) % cards.count
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.textSecondary)
                    }

                    Spacer()

                    if let status = widget.status {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.link)
                            .lineLimit(1)
                    }

                    Button("写一条") {
                        widget.composeMode = true
                        widget.status = nil
                    }
                    .buttonStyle(AimoTintedButtonStyle())
                }
            } else {
                Spacer()
                VStack(spacing: 10) {
                    Text("今天还没有回顾卡片")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 8) {
                        Button("刷新") {
                            Task { await app.refreshWidgetIfNeeded(force: true) }
                        }
                        .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                        Button("快速记录") {
                            widget.composeMode = true
                        }
                        .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                    }
                }
                .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(14)
    }

    private var composeBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            NativeTextEditor(
                text: Binding(
                    get: { widget.draftText },
                    set: { app.updateWidgetDraft($0) }
                ),
                fontSize: 13.5,
                placeholder: "随手记下想法…（⌘↵ 保存为私密笔记，Esc 返回）",
                onCommit: {
                    Task { await app.submitWidgetQuickNote() }
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(8)
            .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            HStack(spacing: 8) {
                Label("私密", systemImage: "lock")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)

                if let status = widget.status {
                    Text(status)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Theme.warning)
                        .lineLimit(1)
                }

                Spacer()

                Button("返回") {
                    widget.composeMode = false
                }
                .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                .keyboardShortcut(.escape, modifiers: [])

                Button {
                    Task { await app.submitWidgetQuickNote() }
                } label: {
                    if widget.saving {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Text("保存 (⌘↵)")
                    }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                .disabled(widget.saving || widget.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(13)
    }
}
