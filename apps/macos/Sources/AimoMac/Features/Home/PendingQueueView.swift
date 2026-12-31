import SwiftUI

struct PendingQueueView: View {
    @ObservedObject var app: AppCoordinator

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("待同步队列")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("本地更改先原子落盘，再以幂等与乐观锁安全同步至云端")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                Button {
                    Task { await app.syncEngine.syncQueued() }
                } label: {
                    HStack(spacing: 5) {
                        if app.syncEngine.isSyncing { ProgressView().controlSize(.small).tint(.white) }
                        Text("立即同步")
                    }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                .disabled(app.syncEngine.isSyncing || app.syncEngine.queue.isEmpty)
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .background(Theme.canvas)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            if app.syncEngine.queue.isEmpty {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accentSoft).frame(width: 64, height: 64)
                        Image(systemName: "checkmark.icloud.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(Theme.link)
                    }
                    Text("全部更改已同步")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("离线记录与待上传附件会安全暂存在此列表")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(app.syncEngine.queue) { item in
                            pendingRow(item)
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: 740)
                }
                .background(Theme.canvas)
            }
        }
    }

    private func pendingRow(_ item: PendingSyncItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                stateBadge(item.state)
                Text(item.mode == "create" ? "新建笔记" : "编辑笔记")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(AimoDateFormat.fullStamp(item.createdAt))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
            }

            Text(item.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（纯附件笔记）" : item.content)
                .font(.system(size: 14))
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(4)
                .lineLimit(4)

            if !item.localAttachments.isEmpty {
                Text("含 \(item.localAttachments.count) 个本地附件 · \(AimoDateFormat.fileSize(item.totalPendingBytes))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
            }

            Text(item.hint)
                .font(.system(size: 12))
                .foregroundStyle(item.state == .conflict || item.state == .uncertain ? Theme.warning : Theme.textTertiary)

            HStack(spacing: 8) {
                switch item.state {
                case .conflict:
                    Button("另存为私密新笔记") {
                        Task { await app.syncEngine.saveConflictAsNewPrivateMemo(itemId: item.id) }
                    }
                    .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))

                    if let serverMemo = item.serverMemo {
                        Button("查看云端版本") {
                            app.activeSection = .home
                            app.selectMemo(serverMemo.memoId)
                        }
                        .buttonStyle(AimoTintedButtonStyle())
                    }
                case .uncertain, .failed:
                    Button("我已核对，手动重发") {
                        Task { await app.syncEngine.manualRetry(itemId: item.id) }
                    }
                    .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                case .queued:
                    Button("同步此条") {
                        Task { await app.syncEngine.manualRetry(itemId: item.id) }
                    }
                    .buttonStyle(AimoTintedButtonStyle())
                case .syncing:
                    ProgressView().controlSize(.small)
                }

                if item.state != .syncing {
                    Button("编辑") {
                        app.editorTarget = EditorTarget(mode: .editPending(item))
                    }
                    .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                }

                Spacer()

                if item.state != .syncing {
                    Button("放弃此条") {
                        app.syncEngine.discard(itemId: item.id)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.danger)
                }
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }

    private func stateBadge(_ state: PendingSyncState) -> some View {
        let (title, fg, bg): (String, Color, Color) = switch state {
        case .queued: ("等待同步", Theme.link, Theme.accentSoft)
        case .syncing: ("同步中", Theme.link, Theme.accentSoft)
        case .uncertain: ("待核对", Theme.warning, Theme.warningBg)
        case .conflict: ("版本冲突 409", Theme.danger, Theme.dangerBg)
        case .failed: ("同步失败", Theme.danger, Theme.dangerBg)
        }
        return Text(title)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(bg, in: Capsule())
    }
}
