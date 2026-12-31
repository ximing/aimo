import SwiftUI

struct SpacedRepetitionView: View {
    @ObservedObject var app: AppCoordinator
    @State private var showSettingsPopover = false
    @State private var draftEnabled = true
    @State private var draftLimit = 20

    var body: some View {
        VStack(spacing: 0) {
            // Clean Editorial Header
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("复习卡片")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("今日待复习 \(app.reviewTotalDue) 张 · 题库 \(app.srTotalCards) 张 · 本轮完成 \(app.reviewCompletedCount) 张")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()

                Button {
                    draftEnabled = app.srSettings?.srEnabled ?? true
                    draftLimit = app.srSettings?.srDailyLimit ?? app.reviewDailyLimit
                    showSettingsPopover = true
                } label: {
                    Label("复习策略", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                .popover(isPresented: $showSettingsPopover) {
                    srSettingsPopover
                }

                AimoIconButton(systemName: "arrow.clockwise", helpText: "刷新今日复习队列") {
                    Task { await app.loadDueReviewCards() }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 14)
            .background(Theme.canvas)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            ZStack {
                Theme.canvas.ignoresSafeArea()

                if app.reviewLoading {
                    ProgressView("正在加载今日复习卡片…")
                } else if let error = app.reviewError {
                    VStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Theme.warningBg).frame(width: 56, height: 56)
                            Image(systemName: "exclamationmark.triangle")
                                .font(.system(size: 24))
                                .foregroundStyle(Theme.warning)
                        }
                        Text(error)
                            .font(.system(size: 13.5))
                            .foregroundStyle(Theme.textSecondary)
                        Button("重试") {
                            Task { await app.loadDueReviewCards() }
                        }
                        .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                    }
                } else if let card = app.currentReviewCard {
                    reviewCardStage(card)
                } else {
                    emptyOrCompletedState
                }
            }
        }
        .task {
            if app.reviewCards.isEmpty && !app.reviewLoading {
                await app.loadDueReviewCards()
            }
        }
    }

    private func reviewCardStage(_ card: SRCard) -> some View {
        VStack(spacing: 20) {
            HStack(spacing: 10) {
                Text("第 \(app.reviewIndex + 1) / \(app.reviewCards.count) 张")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.link)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4.5)
                    .background(Theme.accentSoft, in: Capsule())

                Spacer()

                Text("间隔 \(card.interval) 天 · 已复习 \(card.repetitions) 次")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textTertiary)

                Button("查看原文") {
                    app.activeSection = .home
                    app.selectMemo(card.memoId)
                }
                .buttonStyle(AimoTintedButtonStyle())
            }

            VStack(alignment: .leading, spacing: 14) {
                if !app.reviewFlipped {
                    VStack(spacing: 18) {
                        Spacer()
                        ZStack {
                            Circle().fill(Theme.accentSoft).frame(width: 58, height: 58)
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 26))
                                .foregroundStyle(Theme.link)
                        }
                        Text(card.memo.title.isEmpty ? "尝试回忆这条笔记的核心内容" : card.memo.title)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Theme.textPrimary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Text("先在脑中主动回忆，再翻面核对原文")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textTertiary)
                        Button("显示答案（空格）") {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                app.reviewFlipped = true
                            }
                        }
                        .buttonStyle(AimoPrimaryButtonStyle(compact: false, pill: true))
                        .keyboardShortcut(.space, modifiers: [])
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(showsIndicators: false) {
                        MarkdownTextView(markdown: card.memo.content, fontSize: 15.5, lineSpacing: 6.5)
                            .padding(26)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 300, maxHeight: 440)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
            .shadow(color: Theme.cardShadow, radius: 18, y: 8)

            if app.reviewFlipped {
                HStack(spacing: 10) {
                    ratingButton(.forgot, fg: Theme.danger, bg: Theme.dangerBg, key: "1")
                    ratingButton(.fuzzy, fg: Theme.warning, bg: Theme.warningBg, key: "2")
                    ratingButton(.remembered, fg: Theme.link, bg: Theme.accentSoft, key: "3")
                    ratingButton(.mastered, fg: Theme.categoryFg, bg: Theme.categoryBg, key: "4")
                    ratingButton(.skip, fg: Theme.textSecondary, bg: Theme.subtleSurface, key: "s")
                }
            }
        }
        .padding(28)
        .frame(maxWidth: 680)
    }

    private func ratingButton(_ quality: SRReviewQuality, fg: Color, bg: Color, key: KeyEquivalent) -> some View {
        Button {
            Task { await app.submitReview(quality: quality) }
        } label: {
            VStack(spacing: 3) {
                Text(quality.label)
                    .font(.system(size: 13.5, weight: .semibold))
                Text("按键 \(quality.shortcutHint)")
                    .font(.system(size: 10.5))
                    .opacity(0.72)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .foregroundStyle(fg)
            .background(bg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [])
        .disabled(app.reviewSubmitting)
    }

    private var emptyOrCompletedState: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accentSoft).frame(width: 64, height: 64)
                Image(systemName: app.reviewCompletedCount > 0 ? "checkmark.seal.fill" : "sun.max.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.link)
            }
            Text(app.reviewCompletedCount > 0 ? "今日复习已完成" : "今日暂无到期卡片")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.textPrimary)
            Text(
                app.reviewCompletedCount > 0
                    ? "本次共完成 \(app.reviewCompletedCount) 张卡片，间隔计划已更新。"
                    : "所有符合规则的笔记都在巩固期内。"
            )
            .font(.system(size: 13.5))
            .foregroundStyle(Theme.textSecondary)

            HStack(spacing: 10) {
                Button("刷新队列") {
                    Task { await app.loadDueReviewCards() }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))

                if app.srTotalCards == 0 {
                    Button("导入已有笔记") {
                        Task { await app.importExistingMemosToSR() }
                    }
                    .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                }
            }
            .padding(.top, 4)
        }
        .padding(32)
    }

    private var srSettingsPopover: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("间隔重复策略")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
            HStack {
                Text("启用间隔重复复习")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                Toggle("", isOn: $draftEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
            }
            HStack {
                Text("每日复习上限")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                AimoStepperControl(value: $draftLimit, range: 1...100, step: 5, unit: "张")
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            HStack {
                Button("导入旧笔记") {
                    showSettingsPopover = false
                    Task { await app.importExistingMemosToSR() }
                }
                .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                Spacer()
                Button("保存") {
                    showSettingsPopover = false
                    Task { await app.updateSRSettings(enabled: draftEnabled, dailyLimit: draftLimit) }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
            }
        }
        .padding(16)
        .frame(width: 280)
    }
}
