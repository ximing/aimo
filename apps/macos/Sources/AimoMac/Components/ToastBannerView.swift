import Combine
import SwiftUI

struct ToastItem: Identifiable, Equatable {
    enum Style: Equatable {
        case info
        case success
        case warning
        case error
    }

    let id = UUID()
    let message: String
    let style: Style
    let actionTitle: String?
    let onAction: (() -> Void)?

    init(message: String, style: Style = .info, actionTitle: String? = nil, onAction: (() -> Void)? = nil) {
        self.message = message
        self.style = style
        self.actionTitle = actionTitle
        self.onAction = onAction
    }

    static func == (lhs: ToastItem, rhs: ToastItem) -> Bool {
        lhs.id == rhs.id
            && lhs.message == rhs.message
            && lhs.style == rhs.style
            && lhs.actionTitle == rhs.actionTitle
    }
}

/// Decoupled observable state so showing/dismissing toasts never invalidates the 3-column workspace.
@MainActor
final class ToastCenter: ObservableObject {
    @Published var current: ToastItem?
    private var dismissTask: Task<Void, Never>?

    func show(
        _ message: String,
        style: ToastItem.Style = .info,
        actionTitle: String? = nil,
        durationSeconds: Double? = nil,
        onAction: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()
        current = ToastItem(message: message, style: style, actionTitle: actionTitle, onAction: onAction)
        let seconds = durationSeconds ?? (actionTitle != nil ? 5.2 : 3.2)
        dismissTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            current = nil
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        current = nil
    }
}

struct ToastOverlayView: View {
    @ObservedObject var toastCenter: ToastCenter

    var body: some View {
        Group {
            if let toast = toastCenter.current {
                ToastBannerView(toast: toast) {
                    toastCenter.dismiss()
                }
                .padding(.bottom, 20)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: toastCenter.current)
    }
}

struct ToastBannerView: View {
    let toast: ToastItem
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(iconColor)
            Text(toast.message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.textPrimary)
                .lineLimit(2)

            if let actionTitle = toast.actionTitle, let onAction = toast.onAction {
                Button {
                    onDismiss()
                    onAction()
                } label: {
                    Text(actionTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.link)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Theme.accentSoft, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }

    private var iconName: String {
        switch toast.style {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    private var iconColor: Color {
        switch toast.style {
        case .info: Theme.accent
        case .success: Theme.accent
        case .warning: Theme.warning
        case .error: Theme.danger
        }
    }
}
