import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ComposerSheet: View {
    @ObservedObject var app: AppCoordinator
    let initialSources: [Memo]

    @State private var orderedSources: [Memo] = []
    @State private var draftText: String = ""
    @State private var brief: String = ""
    @State private var aiSuggestion: String = ""
    @State private var isGenerating: Bool = false
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?
    @State private var showDiscardConfirm: Bool = false

    private var hasUnsavedDraft: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !aiSuggestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canGenerateAI: Bool {
        orderedSources.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count >= 2
    }

    private func stableNumber(for item: Memo) -> Int {
        (initialSources.firstIndex(where: { $0.memoId == item.memoId }) ?? 0) + 1
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("组合写作")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Text("引用编号随卡片固定；仅当你主动点击「生成初稿」时才发送所选正文给模型")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()

                Button("导出 Markdown") {
                    exportMarkdownToDisk()
                }
                .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("关闭") {
                    if hasUnsavedDraft {
                        showDiscardConfirm = true
                    } else {
                        app.composerSources = nil
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 6)

                Button {
                    Task { await saveAsPrivateMemo() }
                } label: {
                    HStack(spacing: 5) {
                        if isSaving { ProgressView().controlSize(.small).tint(.white) }
                        Label("保存私密笔记", systemImage: "lock")
                    }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                .disabled(draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(Theme.surface)

            Rectangle().fill(Theme.hairline).frame(height: 1)

            HStack(spacing: 0) {
                // Left: Ordered Source Outline
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("参考卡片（\(orderedSources.count)）")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                        Spacer()
                        Button("拼接原文") {
                            let joined = orderedSources.map { item -> String in
                                let n = stableNumber(for: item)
                                return "[\(n)] \(item.content.trimmingCharacters(in: .whitespacesAndNewlines))"
                            }.joined(separator: "\n\n")
                            appendToDraft(joined)
                        }
                        .buttonStyle(AimoTintedButtonStyle())
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 9) {
                            ForEach(Array(orderedSources.enumerated()), id: \.element.memoId) { idx, item in
                                let num = stableNumber(for: item)
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 6) {
                                        Text("[\(num)]")
                                            .font(.system(size: 12, weight: .bold).monospacedDigit())
                                            .foregroundStyle(Theme.link)
                                        Text(CompositionLogic.sourceName(item))
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(Theme.textPrimary)
                                            .lineLimit(1)
                                        Spacer()
                                        AimoIconButton(systemName: "arrow.up", helpText: "上移", size: 22, iconSize: 10.5) {
                                            orderedSources = CompositionLogic.moveSource(orderedSources, from: idx, to: idx - 1)
                                        }
                                        .disabled(idx == 0)
                                        AimoIconButton(systemName: "arrow.down", helpText: "下移", size: 22, iconSize: 10.5) {
                                            orderedSources = CompositionLogic.moveSource(orderedSources, from: idx, to: idx + 1)
                                        }
                                        .disabled(idx == orderedSources.count - 1)
                                    }

                                    Text(item.plainSummary)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineSpacing(3)
                                        .lineLimit(3)

                                    HStack(spacing: 8) {
                                        Button("插入 [\(num)]") {
                                            appendToDraft("[\(num)]", separator: " ")
                                        }
                                        .buttonStyle(AimoTintedButtonStyle())

                                        Button("插入摘录") {
                                            appendToDraft("> \(item.plainSummary) [\(num)]")
                                        }
                                        .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                                    }
                                }
                                .padding(12)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 14)
                    }
                }
                .frame(width: 320)
                .background(Theme.canvas)

                Rectangle().fill(Theme.hairline).frame(width: 1)

                // Right: Writing Canvas + Optional AI Assist
                VStack(alignment: .leading, spacing: 12) {
                    NativeTextEditor(
                        text: $draftText,
                        fontSize: 15,
                        placeholder: "在这里组合你的卡片内容，支持 Markdown 与 [1] 引用角标…",
                        onCommit: {
                            if !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isSaving {
                                Task { await saveAsPrivateMemo() }
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(14)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("可选：告诉 AI 你的写作目标或结构要求…", text: $brief)
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .padding(.horizontal, 12)
                                .frame(height: 36)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

                            Button {
                                Task { await generateAIDraft() }
                            } label: {
                                HStack(spacing: 5) {
                                    if isGenerating { ProgressView().controlSize(.small) }
                                    Label("生成初稿", systemImage: "sparkles")
                                }
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                            .disabled(!canGenerateAI || isGenerating)
                        }

                        if !aiSuggestion.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text("AI 初稿建议")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.link)
                                    Spacer()
                                    Button("追加到正文") {
                                        appendToDraft(aiSuggestion)
                                        aiSuggestion = ""
                                    }
                                    .buttonStyle(AimoTintedButtonStyle())
                                    Button("替换正文") {
                                        draftText = aiSuggestion
                                        aiSuggestion = ""
                                    }
                                    .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))
                                    Button("丢弃") { aiSuggestion = "" }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 12))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                ScrollView {
                                    Text(aiSuggestion)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineSpacing(4)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .textSelection(.enabled)
                                }
                                .frame(maxHeight: 115)
                            }
                            .padding(12)
                            .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.danger)
                        }
                    }
                }
                .padding(16)
                .background(Theme.canvas)
            }
        }
        .frame(width: 920, height: 620)
        .onAppear { orderedSources = initialSources }
        .alert("放弃未保存的组合写作草稿？", isPresented: $showDiscardConfirm) {
            Button("继续编辑", role: .cancel) {}
            Button("放弃并关闭", role: .destructive) {
                app.composerSources = nil
            }
        } message: {
            Text("当前正文或 AI 初稿尚未保存，关闭后将不会保留。")
        }
    }

    private func appendToDraft(_ snippet: String, separator: String = "\n\n") {
        if draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            draftText = snippet
        } else {
            draftText += separator + snippet
        }
    }

    private func generateAIDraft() async {
        guard let api = app.currentAPI, canGenerateAI else { return }
        isGenerating = true
        errorMessage = nil
        defer { isGenerating = false }

        let nonEmptyOrdered = orderedSources.filter { !$0.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let numberMap = nonEmptyOrdered.map { stableNumber(for: $0) }

        do {
            let rawDraft = try await api.composeMemos(sources: nonEmptyOrdered, brief: brief)
            aiSuggestion = CompositionLogic.remapReferences(rawDraft, numbers: numberMap)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func exportMarkdownToDisk() {
        let full = CompositionLogic.documentWithSources(
            text: draftText,
            sources: initialSources,
            origin: app.origin
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = CompositionLogic.suggestedMarkdownFilename(for: full)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try full.write(to: url, atomically: true, encoding: .utf8)
            app.showToast("已导出 Markdown 到 \(url.lastPathComponent)", style: .success)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveAsPrivateMemo() async {
        let finalContent = CompositionLogic.documentWithSources(
            text: draftText,
            sources: initialSources,
            origin: app.origin
        )
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }
        do {
            _ = try app.syncEngine.enqueueCreate(
                content: finalContent,
                categoryId: nil,
                tags: [],
                relationIds: orderedSources.map(\.memoId),
                isPublic: false
            )
            app.composerSources = nil
            app.showToast("已将组合写作保存为私密关联笔记", style: .success)
            Task { await app.syncEngine.syncQueued() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
