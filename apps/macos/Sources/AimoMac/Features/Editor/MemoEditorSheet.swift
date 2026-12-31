import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Dual-mode native editor: embeds seamlessly in the right pane (aligned with
/// apps/harmony/docs/expanded-editor.jpg & dark-editor.jpg) or presents as a sheet.
struct MemoEditorSheet: View {
    @ObservedObject var app: AppCoordinator
    let target: EditorTarget
    var inline: Bool = false

    @State private var content: String = ""
    @State private var categoryId: String? = nil
    @State private var selectedTags: [String] = []
    @State private var newTagInput: String = ""
    @State private var relationIds: [String] = []
    @State private var isPublic: Bool = false
    @State private var sourceURL: String = ""
    @State private var existingAttachments: [Attachment] = []
    @State private var localAttachments: [LocalAttachmentDraft] = []

    @StateObject private var audioRecorder = AudioRecorderManager()
    @State private var isTranscribingAudio = false

    @State private var pendingDraftToRestore: MemoDraft?
    @State private var isGeneratingTags = false
    @State private var isRunningOCR = false
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var showRelationPicker = false
    @State private var relationSearchText = ""
    @State private var relationSearchResults: [Memo] = []
    @State private var isSearchingRelations = false
    @State private var showInlineCreateCategory = false
    @State private var inlineNewCategoryName = ""
    @State private var draftSaveTask: Task<Void, Never>?

    private var headerTitle: String {
        switch target.mode {
        case .create: "写笔记"
        case .edit: "编辑笔记"
        case .editPending: "编辑待同步笔记"
        }
    }

    private var canSave: Bool {
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !existingAttachments.isEmpty
            || !localAttachments.isEmpty
    }

    private var currentCategoryLabel: String {
        guard let categoryId,
              let name = app.categoryNameById[categoryId]
        else { return "未分类" }
        return name
    }

    private var tagSuggestions: [Tag] {
        let selectedLower = Set(selectedTags.map { $0.lowercased() })
        let query = newTagInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .lowercased()
        return app.tags.filter { tag in
            let lower = tag.name.lowercased()
            if selectedLower.contains(lower) { return false }
            if !query.isEmpty && !lower.contains(query) { return false }
            return true
        }
        .prefix(12)
        .map { $0 }
    }

    private var relationCandidates: [Memo] {
        let q = relationSearchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !relationSearchResults.isEmpty {
            return relationSearchResults
        }
        let excludeId: String? = if case .edit(let m) = target.mode { m.memoId } else { nil }
        let base = app.memos.filter { $0.memoId != excludeId }
        if q.isEmpty {
            return Array(base.prefix(30))
        }
        return base.filter {
            $0.content.lowercased().contains(q)
                || $0.firstLineTitle.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Clean Editorial Header (aligned with expanded-editor.jpg)
            HStack {
                Button("取消") {
                    dismissWithoutSaving()
                }
                .buttonStyle(.plain)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Text(headerTitle)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.textPrimary)

                Spacer()

                Button {
                    Task { await saveMemo() }
                } label: {
                    HStack(spacing: 5) {
                        if isSaving { ProgressView().controlSize(.small).tint(.white) }
                        Text("保存")
                    }
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))
                .disabled(!canSave || isSaving || audioRecorder.isRecording)
            }
            .padding(.horizontal, 20)
            .frame(height: Theme.headerHeight)
            .background(Theme.canvas)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Draft recovery banner
                    if pendingDraftToRestore != nil {
                        HStack(spacing: 10) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(Theme.warning)
                            Text("检测到上次未保存草稿")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Button("恢复草稿") { restorePendingDraft() }
                                .buttonStyle(AimoTintedButtonStyle())
                            Button("丢弃") { discardPendingDraft() }
                                .buttonStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Theme.warningBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    // Active Voice Recording Strip
                    if audioRecorder.isRecording || isTranscribingAudio {
                        voiceRecordingBanner
                    }

                    // Card 1: Pure Writing Surface + Mint Tool Pills
                    VStack(alignment: .leading, spacing: 12) {
                        NativeTextEditor(
                            text: $content,
                            fontSize: 15,
                            placeholder: "记录当下的想法…（支持 Markdown、拖入图片/文件、⌘V 粘贴图片、⌘↵ 保存）",
                            onCommit: {
                                if canSave && !isSaving && !audioRecorder.isRecording {
                                    Task { await saveMemo() }
                                }
                            },
                            onDropFiles: { urls in
                                stageDroppedFiles(urls)
                            },
                            onPasteImageData: { data, filename in
                                stagePastedImage(data: data, filename: filename)
                            }
                        )
                        .frame(minHeight: inline ? 240 : 200)
                        .onChange(of: content) { _, _ in scheduleDraftPersist() }

                        if !existingAttachments.isEmpty || !localAttachments.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(existingAttachments) { att in
                                        attachmentPill(
                                            name: att.filename,
                                            subtitle: AimoDateFormat.fileSize(att.size),
                                            pending: false,
                                            localImageURL: nil,
                                            canOCR: att.isImage,
                                            onOCR: att.isImage ? {
                                                Task { await runOCROnExistingAttachment(att) }
                                            } : nil
                                        ) {
                                            existingAttachments.removeAll { $0.attachmentId == att.attachmentId }
                                            scheduleDraftPersist()
                                        }
                                    }
                                    ForEach(localAttachments) { att in
                                        let isImg = att.mimeType.lowercased().hasPrefix("image/")
                                        let previewURL = isImg ? app.accountStore?.localAttachmentURL(for: att) : nil
                                        attachmentPill(
                                            name: att.filename,
                                            subtitle: "待上传 · \(AimoDateFormat.fileSize(att.size))",
                                            pending: true,
                                            localImageURL: previewURL,
                                            canOCR: isImg && previewURL != nil,
                                            onOCR: previewURL.map { url in
                                                { Task { await runOCROnFile(url: url, local: app.preferLocalOCR) } }
                                            }
                                        ) {
                                            localAttachments.removeAll { $0.id == att.id }
                                            app.accountStore?.removeLocalAttachment(att)
                                            scheduleDraftPersist()
                                        }
                                    }
                                }
                            }
                        }

                        // Mint action pills (directly echoing expanded-editor.jpg)
                        HStack(spacing: 6) {
                            Button {
                                pickAttachments()
                            } label: {
                                Label("文件", systemImage: "paperclip")
                                    .lineLimit(1)
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                            .fixedSize()

                            Button {
                                Task { await toggleRecordingStart() }
                            } label: {
                                Label(audioRecorder.isRecording ? "录音中" : "录音", systemImage: "mic")
                                    .lineLimit(1)
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                            .fixedSize()
                            .disabled(audioRecorder.isRecording || isTranscribingAudio)

                            Menu {
                                Button("本机 Vision 离线识字（免费）") {
                                    pickImageForOCR(local: true)
                                }
                                Button("Aimo 云端 OCR（支持图片与 PDF）") {
                                    pickImageForOCR(local: false)
                                }
                            } label: {
                                Label(isRunningOCR ? "识字中" : "识字", systemImage: "text.viewfinder")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Theme.link)
                                    .lineLimit(1)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6.5)
                            .background(Theme.accentSoft, in: Capsule())
                            .disabled(isRunningOCR)

                            Button {
                                Task { await runGenerateTags() }
                            } label: {
                                HStack(spacing: 4) {
                                    if isGeneratingTags {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "sparkles")
                                    }
                                    Text("AI 标签")
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(AimoTintedButtonStyle())
                            .fixedSize()
                            .disabled(isGeneratingTags || content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Spacer(minLength: 4)

                            Text("⌘↵")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textTertiary)
                                .lineLimit(1)
                                .fixedSize()
                                .help("按 ⌘↵ 快速保存")
                        }
                    }
                    .padding(18)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

                    // Card 2: Grouped Metadata Rows (Category / Tags / Relations / Source / Visibility)
                    VStack(spacing: 0) {
                        // Category Row (with inline "+ 新建分类…")
                        HStack {
                            Text("分类")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            Spacer()
                            Menu {
                                Button("未分类") {
                                    categoryId = nil
                                    scheduleDraftPersist()
                                }
                                Divider()
                                ForEach(app.categories) { cat in
                                    Button {
                                        categoryId = cat.categoryId
                                        scheduleDraftPersist()
                                    } label: {
                                        if categoryId == cat.categoryId {
                                            Label(cat.name, systemImage: "checkmark")
                                        } else {
                                            Text(cat.name)
                                        }
                                    }
                                }
                                Divider()
                                Button("+ 新建分类…") {
                                    inlineNewCategoryName = ""
                                    showInlineCreateCategory = true
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Text(currentCategoryLabel)
                                        .font(.system(size: 13))
                                        .foregroundStyle(Theme.textSecondary)
                                    Text("选择")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Theme.link)
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)

                        Divider().padding(.leading, 18)

                        // Tags Row (with existing tag quick-pick suggestions)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("标签")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Text("\(selectedTags.count) 个")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Theme.textTertiary)
                            }

                            FlowWrapLayout(spacing: 7) {
                                ForEach(selectedTags, id: \.self) { tag in
                                    HStack(spacing: 5) {
                                        Text("#\(tag)")
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(.white)
                                        Button {
                                            selectedTags.removeAll { $0 == tag }
                                            scheduleDraftPersist()
                                        } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 9.5, weight: .bold))
                                                .foregroundStyle(.white.opacity(0.85))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Theme.accent, in: Capsule())
                                }

                                TextField("+ 输入标签回车", text: $newTagInput)
                                    .textFieldStyle(.plain)
                                    .font(.system(size: 12.5))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .frame(width: 124)
                                    .background(Theme.subtleSurface, in: Capsule())
                                    .onSubmit { addTagFromInput() }
                            }

                            if !tagSuggestions.isEmpty {
                                FlowWrapLayout(spacing: 6) {
                                    ForEach(tagSuggestions) { tag in
                                        Button {
                                            if !selectedTags.contains(tag.name) {
                                                selectedTags.append(tag.name)
                                                newTagInput = ""
                                                scheduleDraftPersist()
                                            }
                                        } label: {
                                            Text("+ #\(tag.name)")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(Theme.textSecondary)
                                                .padding(.horizontal, 8.5)
                                                .padding(.vertical, 3.5)
                                                .background(Theme.subtleSurface, in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)

                        Divider().padding(.leading, 18)

                        // Relations Row
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("引用")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Spacer()
                                Button("选择") {
                                    relationSearchText = ""
                                    relationSearchResults = []
                                    showRelationPicker = true
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.link)
                                .popover(isPresented: $showRelationPicker) {
                                    relationPickerPopover
                                }
                            }

                            if !relationIds.isEmpty {
                                FlowWrapLayout(spacing: 6) {
                                    ForEach(relationIds, id: \.self) { relId in
                                        let title = app.memos.first(where: { $0.memoId == relId })?.firstLineTitle
                                            ?? relationSearchResults.first(where: { $0.memoId == relId })?.firstLineTitle
                                            ?? relId
                                        HStack(spacing: 5) {
                                            Image(systemName: "link")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(Theme.link)
                                            Text(String(title.prefix(26)))
                                                .font(.system(size: 12))
                                                .foregroundStyle(Theme.textPrimary)
                                            Button {
                                                relationIds.removeAll { $0 == relId }
                                                scheduleDraftPersist()
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 9))
                                                    .foregroundStyle(Theme.textTertiary)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4.5)
                                        .background(Theme.subtleSurface, in: Capsule())
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)

                        Divider().padding(.leading, 18)

                        // Source URL Row
                        HStack(spacing: 12) {
                            Text("来源")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(Theme.textPrimary)
                            TextField("可选：粘贴文章或参考网页 URL", text: $sourceURL)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.trailing)
                                .onChange(of: sourceURL) { _, _ in scheduleDraftPersist() }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 13)

                        Divider().padding(.leading, 18)

                        // Visibility Row
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("公开笔记")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(Theme.textPrimary)
                                Text(isPublic ? "任何拥有分享链接的人可见" : "仅自己可见")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            Toggle("", isOn: $isPublic)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .tint(Theme.accent)
                                .onChange(of: isPublic) { _, _ in scheduleDraftPersist() }
                        }
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                    }
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))

                    if let errorMessage = errorMessage ?? audioRecorder.errorMessage {
                        HStack(spacing: 6) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.danger)
                            Text(errorMessage)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.danger)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.dangerBg, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 20)
            }
            .background(Theme.canvas)
        }
        .frame(minWidth: inline ? 360 : 660, minHeight: inline ? 460 : 540)
        .background(Theme.canvas)
        .onAppear { initializeState() }
        .onChange(of: target.id) { _, _ in initializeState() }
        .onReceive(app.incomingCaptureSubject) { incomingText, urls, payloads in
            if let incomingText, !incomingText.isEmpty {
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    content = incomingText
                } else {
                    content += "\n\n" + incomingText
                }
                scheduleDraftPersist()
            }
            if !urls.isEmpty { stageDroppedFiles(urls) }
            for media in payloads {
                stagePastedImage(data: media.data, filename: media.filename, mimeType: media.mimeType)
            }
        }
        .onDisappear {
            draftSaveTask?.cancel()
            audioRecorder.cancelRecording()
        }
        .alert("新建分类", isPresented: $showInlineCreateCategory) {
            TextField("分类名称", text: $inlineNewCategoryName)
            Button("取消", role: .cancel) { inlineNewCategoryName = "" }
            Button("创建并选择") {
                let name = inlineNewCategoryName
                inlineNewCategoryName = ""
                Task {
                    if let created = await app.createCategory(name: name) {
                        categoryId = created.categoryId
                        scheduleDraftPersist()
                    }
                }
            }
        }
    }

    private var voiceRecordingBanner: some View {
        HStack(spacing: 10) {
            if isTranscribingAudio {
                ProgressView().controlSize(.small)
                Text("正在上传录音并调用云端 ASR 转文字…")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
            } else {
                Circle()
                    .fill(Theme.danger)
                    .frame(width: 9, height: 9)
                Text(AudioRecorderManager.formattedDuration(audioRecorder.elapsedSeconds))
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)

                // Live microphone level bar
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.border)
                        Capsule()
                            .fill(Theme.accent)
                            .frame(width: max(4, geo.size.width * CGFloat(audioRecorder.meterLevel)))
                    }
                }
                .frame(width: 66, height: 6)

                Spacer()

                Button("附加音频") {
                    finishRecording(transcribe: false)
                }
                .buttonStyle(AimoSecondaryButtonStyle(compact: true, pill: true))

                Button("停止并转文字") {
                    finishRecording(transcribe: true)
                }
                .buttonStyle(AimoPrimaryButtonStyle(compact: true, pill: true))

                Button("取消") {
                    audioRecorder.cancelRecording()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isTranscribingAudio ? Theme.accent.opacity(0.45) : Theme.danger.opacity(0.45), lineWidth: 1)
        )
    }

    private func attachmentPill(
        name: String,
        subtitle: String,
        pending: Bool,
        localImageURL: URL?,
        canOCR: Bool,
        onOCR: (() -> Void)?,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 8) {
            if let localImageURL {
                LocalStagedThumb(url: localImageURL)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            } else {
                Image(systemName: pending ? "arrow.up.circle.fill" : "paperclip")
                    .font(.system(size: 12))
                    .foregroundStyle(pending ? Theme.warning : Theme.link)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(Theme.textTertiary)
            }
            .frame(maxWidth: 144, alignment: .leading)

            if canOCR, let onOCR {
                Button(action: onOCR) {
                    Image(systemName: "text.viewfinder")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Theme.link)
                        .frame(width: 22, height: 22)
                        .background(Theme.accentSoft, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(isRunningOCR)
                .help("提取此图文字到正文")
            }

            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var relationPickerPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择要引用的笔记")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.textPrimary)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.textTertiary)
                TextField("搜索笔记（回车查全库）", text: $relationSearchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .onChange(of: relationSearchText) { _, val in
                        if val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            relationSearchResults = []
                        }
                    }
                    .onSubmit {
                        Task { await searchRelationsRemote() }
                    }
                if isSearchingRelations {
                    ProgressView().controlSize(.mini)
                } else if !relationSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button("全库") {
                        Task { await searchRelationsRemote() }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.link)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if relationCandidates.isEmpty {
                        Text("未找到匹配笔记，按回车可检索云端全库")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textTertiary)
                            .padding(.vertical, 20)
                            .frame(maxWidth: .infinity)
                    } else {
                        ForEach(relationCandidates) { item in
                            let checked = relationIds.contains(item.memoId)
                            Button {
                                if checked {
                                    relationIds.removeAll { $0 == item.memoId }
                                } else {
                                    relationIds.append(item.memoId)
                                }
                                scheduleDraftPersist()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(checked ? Theme.accent : Theme.textTertiary)
                                    Text(item.firstLineTitle)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(checked ? Theme.accentSoft : .clear, in: RoundedRectangle(cornerRadius: 7))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .frame(width: 320, height: 240)
        }
        .padding(12)
    }

    private func searchRelationsRemote() async {
        let q = relationSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, let api = app.currentAPI else { return }
        isSearchingRelations = true
        defer { isSearchingRelations = false }
        var searchFilter = MemoFilter()
        searchFilter.search = q
        if let res = try? await api.listMemos(filter: searchFilter, page: 1, limit: 20) {
            let excludeId: String? = if case .edit(let m) = target.mode { m.memoId } else { nil }
            relationSearchResults = res.items.filter { $0.memoId != excludeId }
        }
    }

    // MARK: - Lifecycle & Drafts

    private func initializeState() {
        errorMessage = nil
        pendingDraftToRestore = nil
        localAttachments = []
        switch target.mode {
        case .create:
            content = target.initialText
            categoryId = app.filter.categoryId == MemoFilter.uncategorizedSentinel ? nil : app.filter.categoryId
            selectedTags = []
            isPublic = false
            sourceURL = ""
            existingAttachments = []
            relationIds = target.quotedMemo.map { [$0.memoId] } ?? []
        case .edit(let memo):
            content = memo.content
            categoryId = memo.categoryId
            selectedTags = memo.tags?.map(\.name) ?? []
            relationIds = memo.relations?.map(\.memoId) ?? []
            isPublic = memo.isPublic ?? false
            sourceURL = memo.source ?? ""
            existingAttachments = memo.attachments ?? []
        case .editPending(let pending):
            content = pending.content
            categoryId = pending.categoryId
            selectedTags = pending.tags
            relationIds = pending.relationIds
            isPublic = pending.isPublic
            sourceURL = pending.source ?? ""
            existingAttachments = pending.existingAttachments
            localAttachments = pending.localAttachments
        }

        if !target.initialDroppedFiles.isEmpty {
            stageDroppedFiles(target.initialDroppedFiles)
        }
        if !target.initialDroppedMedia.isEmpty {
            for media in target.initialDroppedMedia {
                stagePastedImage(data: media.data, filename: media.filename, mimeType: media.mimeType)
            }
        }

        let hasIncomingPayload = !target.initialText.isEmpty
            || !target.initialDroppedFiles.isEmpty
            || !target.initialDroppedMedia.isEmpty
        if !hasIncomingPayload,
           let saved = app.accountStore?.loadDraft(key: target.draftKey), saved.hasMeaningfulContent {
            pendingDraftToRestore = saved
        }
    }

    private func restorePendingDraft() {
        guard let draft = pendingDraftToRestore else { return }
        content = draft.content
        categoryId = draft.categoryId
        selectedTags = draft.tags
        relationIds = draft.relationIds
        isPublic = draft.isPublic
        sourceURL = draft.source ?? ""
        existingAttachments = draft.existingAttachments
        localAttachments = draft.pendingAttachments
        pendingDraftToRestore = nil
    }

    private func discardPendingDraft() {
        if let draft = pendingDraftToRestore, let store = app.accountStore {
            let activeQueueIds = Set(app.syncEngine.queue.flatMap { $0.localAttachments.map(\.id) })
            let liveEditorIds = Set(localAttachments.map(\.id))
            for att in draft.pendingAttachments where !activeQueueIds.contains(att.id) && !liveEditorIds.contains(att.id) {
                store.removeLocalAttachment(att)
            }
        }
        app.accountStore?.deleteDraft(key: target.draftKey)
        pendingDraftToRestore = nil
    }

    private func scheduleDraftPersist() {
        draftSaveTask?.cancel()
        draftSaveTask = Task {
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            persistDraftNow()
        }
    }

    private func persistDraftNow() {
        guard let store = app.accountStore else { return }
        var expected: Int64? = nil
        var memoId: String? = nil
        switch target.mode {
        case .edit(let m):
            expected = m.updatedAt
            memoId = m.memoId
        case .editPending(let item):
            expected = item.expectedUpdatedAt
            memoId = item.targetMemoId
        case .create:
            break
        }
        let cleanSource = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = MemoDraft(
            key: target.draftKey,
            memoId: memoId,
            content: content,
            categoryId: categoryId,
            tags: selectedTags,
            relationIds: relationIds,
            isPublic: isPublic,
            source: cleanSource.isEmpty ? nil : cleanSource,
            existingAttachments: existingAttachments,
            pendingAttachments: localAttachments,
            expectedUpdatedAt: expected,
            updatedAt: Int64(Date().timeIntervalSince1970 * 1000)
        )
        if draft.hasMeaningfulContent {
            try? store.saveDraft(draft)
        } else {
            store.deleteDraft(key: target.draftKey)
        }
    }

    private func dismissWithoutSaving() {
        if audioRecorder.isRecording || isTranscribingAudio {
            app.showToast("正在录音或转写中，请先停止或取消录音", style: .warning)
            return
        }
        audioRecorder.cancelRecording()
        draftSaveTask?.cancel()
        persistDraftNow()
        app.editorTarget = nil
    }

    // MARK: - Voice Recording & Cloud ASR

    private func toggleRecordingStart() async {
        errorMessage = nil
        _ = await audioRecorder.startRecording()
    }

    private func finishRecording(transcribe: Bool) {
        guard let tempAudioURL = audioRecorder.stopRecording() else { return }
        guard let store = app.accountStore else {
            try? FileManager.default.removeItem(at: tempAudioURL)
            return
        }
        guard existingAttachments.count + localAttachments.count < 9 else {
            errorMessage = "单条笔记最多支持 9 个附件。"
            try? FileManager.default.removeItem(at: tempAudioURL)
            return
        }
        do {
            let staged = try store.stageLocalFile(
                sourceURL: tempAudioURL,
                filename: tempAudioURL.lastPathComponent,
                mimeType: "audio/mp4"
            )
            try? FileManager.default.removeItem(at: tempAudioURL)
            localAttachments.append(staged)
            scheduleDraftPersist()

            if transcribe {
                Task { await uploadAndTranscribeAudio(staged) }
            } else {
                app.showToast("录音已作为音频附件加入笔记", style: .success)
            }
        } catch {
            try? FileManager.default.removeItem(at: tempAudioURL)
            errorMessage = error.localizedDescription
        }
    }

    private func uploadAndTranscribeAudio(_ staged: LocalAttachmentDraft) async {
        guard let api = app.currentAPI, let store = app.accountStore else {
            app.showToast("录音已暂存本地，联网后可保存上传", style: .warning)
            return
        }
        isTranscribingAudio = true
        errorMessage = nil
        defer { isTranscribingAudio = false }

        do {
            let fileURL = store.localAttachmentURL(for: staged)
            let uploaded = try await api.uploadAttachment(
                fileURL: fileURL,
                filename: staged.filename,
                mimeType: staged.mimeType,
                clientRequestId: staged.clientRequestId
            )
            // Promote staged local attachment to uploaded existing attachment so it won't re-upload
            localAttachments.removeAll { $0.id == staged.id }
            store.removeLocalAttachment(staged)
            if !existingAttachments.contains(where: { $0.attachmentId == uploaded.attachmentId }) {
                existingAttachments.append(uploaded)
            }
            scheduleDraftPersist()

            guard let resolvedURL = AimoProtocol.resolveMediaURL(uploaded.url, origin: api.origin) else {
                app.showToast("录音已上传（无法解析云端转写地址）", style: .warning)
                return
            }
            let transcript = try await api.transcribeAudio(fileURLs: [resolvedURL.absoluteString])
            if transcript.isEmpty {
                app.showToast("录音已保存，但云端未识别到语音文字", style: .warning)
            } else {
                if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    content = transcript
                } else {
                    content += "\n\n" + transcript
                }
                scheduleDraftPersist()
                app.showToast("语音转写完成，已填入正文", style: .success)
            }
        } catch {
            app.showToast("录音已保留为附件；转写失败：\(error.localizedDescription)", style: .warning)
        }
    }

    // MARK: - Actions

    private func addTagFromInput() {
        let cleaned = newTagInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else { return }
        if !selectedTags.contains(cleaned) {
            selectedTags.append(cleaned)
            scheduleDraftPersist()
        }
        newTagInput = ""
    }

    private func pickAttachments() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        stageDroppedFiles(panel.urls)
    }

    private func stageDroppedFiles(_ urls: [URL]) {
        guard let store = app.accountStore else { return }
        let total = existingAttachments.count + localAttachments.count
        let remaining = max(0, 9 - total)
        guard remaining > 0 else {
            errorMessage = "单条笔记最多支持 9 个附件。"
            return
        }
        errorMessage = nil
        var stagedCount = 0
        for url in urls.prefix(remaining) {
            guard url.isFileURL else { continue }
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
                continue
            }
            let filename = url.lastPathComponent
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            do {
                let staged = try store.stageLocalFile(sourceURL: url, filename: filename, mimeType: mime)
                localAttachments.append(staged)
                stagedCount += 1
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        if stagedCount > 0 {
            scheduleDraftPersist()
        }
    }

    private func stagePastedImage(data: Data, filename: String, mimeType: String = "image/png") {
        guard let store = app.accountStore else { return }
        guard existingAttachments.count + localAttachments.count < 9 else {
            errorMessage = "单条笔记最多支持 9 个附件。"
            return
        }
        do {
            let staged = try store.stageLocalData(data, filename: filename, mimeType: mimeType)
            localAttachments.append(staged)
            scheduleDraftPersist()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func pickImageForOCR(local: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = local ? [.image] : [.image, .pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await runOCROnFile(url: url, local: local) }
    }

    private func runOCROnExistingAttachment(_ att: Attachment) async {
        guard let api = app.currentAPI else { return }
        isRunningOCR = true
        errorMessage = nil
        do {
            let fileURL = try await app.mediaCache.fetchLocalFile(for: att, api: api)
            await runOCROnFile(url: fileURL, local: app.preferLocalOCR)
        } catch {
            isRunningOCR = false
            errorMessage = error.localizedDescription
        }
    }

    private func runOCROnFile(url: URL, local: Bool) async {
        isRunningOCR = true
        errorMessage = nil
        defer { isRunningOCR = false }
        do {
            let extracted: String
            if local {
                extracted = try await VisionOCR.recognizeText(from: url)
            } else {
                guard let api = app.currentAPI else { throw AimoError.expired }
                // Off-main-thread file read + base64 encoding
                let dataURL: String = try await Task.detached(priority: .userInitiated) {
                    let raw = try Data(contentsOf: url)
                    let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "image/png"
                    return "data:\(mime);base64,\(raw.base64EncodedString())"
                }.value
                let texts = try await api.parseCloudOCR(base64DataURLs: [dataURL])
                extracted = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !extracted.isEmpty else {
                app.showToast("未识别到文字内容", style: .warning)
                return
            }
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                content = extracted
            } else {
                content += "\n\n" + extracted
            }
            scheduleDraftPersist()
            app.showToast(local ? "本机 Vision 识字完成" : "云端 OCR 识字完成", style: .success)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runGenerateTags() async {
        guard let api = app.currentAPI else { return }
        isGeneratingTags = true
        errorMessage = nil
        defer { isGeneratingTags = false }
        var editId: String? = nil
        if case .edit(let m) = target.mode { editId = m.memoId }
        do {
            let suggested = try await api.generateTags(content: content, memoId: editId)
            for tag in suggested where !selectedTags.contains(tag) {
                selectedTags.append(tag)
            }
            scheduleDraftPersist()
            app.showToast("已补充 \(suggested.count) 个建议标签", style: .success)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveMemo() async {
        guard canSave else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        let trimmedSource = sourceURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalSource: String? = trimmedSource.isEmpty ? nil : trimmedSource

        do {
            switch target.mode {
            case .create:
                let created = try app.syncEngine.enqueueCreate(
                    content: content,
                    categoryId: categoryId,
                    tags: selectedTags,
                    relationIds: relationIds,
                    isPublic: isPublic,
                    source: finalSource,
                    existingAttachments: existingAttachments,
                    localAttachments: localAttachments
                )
                app.selectPendingItem(created.id)
            case .edit(let memo):
                _ = try app.syncEngine.enqueueEdit(
                    memo: memo,
                    content: content,
                    categoryId: categoryId,
                    tags: selectedTags,
                    relationIds: relationIds,
                    isPublic: isPublic,
                    source: finalSource ?? (memo.source != nil ? "" : nil),
                    existingAttachments: existingAttachments,
                    localAttachments: localAttachments
                )
            case .editPending(let pending):
                let updated = try app.syncEngine.updatePendingItem(
                    itemId: pending.id,
                    content: content,
                    categoryId: categoryId,
                    tags: selectedTags,
                    relationIds: relationIds,
                    isPublic: isPublic,
                    source: finalSource,
                    existingAttachments: existingAttachments,
                    localAttachments: localAttachments
                )
                if updated.mode == "create" {
                    app.selectPendingItem(updated.id)
                }
            }
            app.accountStore?.deleteDraft(key: target.draftKey)
            app.editorTarget = nil
            app.showToast(app.online ? "已保存，正在同步…" : "已暂存本地，联网后自动同步", style: .info)
            Task { await app.syncEngine.syncQueued() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Downsampled local image thumbnail for staged attachments in the editor.
private struct LocalStagedThumb: View {
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            Theme.border
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .task(id: url) {
            image = await ImageThumbnailCache.shared.downsample(
                url: url,
                cacheKey: "staged:\(url.lastPathComponent)",
                maxPixelSize: 84
            )
        }
    }
}
