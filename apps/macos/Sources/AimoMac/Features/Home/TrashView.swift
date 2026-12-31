import SwiftUI

struct TrashView: View {
    @ObservedObject var app: AppCoordinator
    @State private var searchInput: String = ""
    @State private var confirmPermanentDelete: Memo?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("回收站")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("共 \(app.trashTotal) 条已删除笔记 · 可随时恢复或彻底清除")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }

                Spacer()

                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                    TextField("搜索回收站", text: $searchInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .frame(width: 170)
                        .onSubmit {
                            Task { await app.loadTrash(keyword: searchInput, page: 1) }
                        }
                    if !searchInput.isEmpty {
                        Button {
                            searchInput = ""
                            Task { await app.loadTrash(keyword: nil, page: 1) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                AimoIconButton(systemName: "arrow.clockwise", helpText: "刷新回收站") {
                    Task { await app.loadTrash(keyword: searchInput, page: 1) }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .background(Theme.canvas)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            if app.isLoadingTrash && app.trashMemos.isEmpty {
                VStack {
                    ProgressView("正在加载回收站…")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            } else if let error = app.trashError, app.trashMemos.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.warning)
                    Text(error)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textSecondary)
                    Button("重试") {
                        Task { await app.loadTrash(keyword: searchInput, page: 1) }
                    }
                    .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            } else if app.trashMemos.isEmpty {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Theme.accentSoft).frame(width: 64, height: 64)
                        Image(systemName: "trash")
                            .font(.system(size: 26))
                            .foregroundStyle(Theme.link)
                    }
                    Text(searchInput.isEmpty ? "回收站为空" : "没有找到匹配的已删笔记")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("删除的笔记会暂存在这里，随时可以一键恢复")
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: 12) {
                        ForEach(app.trashMemos) { memo in
                            trashRow(memo)
                        }

                        if app.trashPage < app.trashTotalPages {
                            HStack(spacing: 8) {
                                if app.isLoadingMoreTrash {
                                    ProgressView().controlSize(.small)
                                }
                                Text(app.isLoadingMoreTrash ? "加载更多…" : "上拉加载更多（\(app.trashMemos.count)/\(app.trashTotal)）")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .onAppear {
                                Task { await app.loadTrash(keyword: searchInput, page: app.trashPage + 1) }
                            }
                        }
                    }
                    .padding(22)
                    .frame(maxWidth: 740)
                }
                .background(Theme.canvas)
            }
        }
        .task {
            if app.trashMemos.isEmpty && !app.isLoadingTrash {
                await app.loadTrash(keyword: nil, page: 1)
            }
        }
        .alert(
            "彻底删除笔记？",
            isPresented: Binding(
                get: { confirmPermanentDelete != nil },
                set: { if !$0 { confirmPermanentDelete = nil } }
            ),
            presenting: confirmPermanentDelete
        ) { memo in
            Button("取消", role: .cancel) { confirmPermanentDelete = nil }
            Button("彻底删除", role: .destructive) {
                confirmPermanentDelete = nil
                Task { await app.permanentlyDeleteFromTrash(memo) }
            }
        } message: { memo in
            Text("「\(String(memo.firstLineTitle.prefix(32)))」将被永久删除，无法恢复。")
        }
    }

    private func trashRow(_ memo: Memo) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let deletedAt = memo.deletedAt {
                    Text("删除于 \(AimoDateFormat.fullStamp(deletedAt))")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(Theme.textTertiary)
                }
                Text("· 创建于 \(AimoDateFormat.fullStamp(memo.createdAt))")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)
                Spacer()
            }

            if !memo.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownTextView(
                    markdown: memo.content,
                    lineLimit: 4,
                    fontSize: 14,
                    lineSpacing: 4.5,
                    selectable: false
                )
            } else {
                Text("（纯附件笔记）")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textTertiary)
            }

            if let count = memo.attachments?.count, count > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.link)
                    Text("含 \(count) 个附件")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
            }

            HStack(spacing: 10) {
                Button("恢复笔记") {
                    Task { await app.restoreFromTrash(memo) }
                }
                .buttonStyle(AimoTintedButtonStyle())

                Spacer()

                Button("彻底删除") {
                    confirmPermanentDelete = memo
                }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Theme.danger)
            }
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
    }
}
