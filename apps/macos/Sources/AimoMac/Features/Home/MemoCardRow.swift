import AppKit
import SwiftUI

/// Clean, airy memo card aligned with Aimo Harmony unfolded/expanded aesthetic:
/// tight date-to-body spacing, generous card padding, subtle inline metadata, soft tint selection.
struct MemoCardRow: View {
    let memo: Memo
    let categoryName: String?
    var pendingEdit: PendingSyncItem? = nil
    let isSelected: Bool
    let isSelectingForCompose: Bool
    let isComposeChecked: Bool
    let api: AimoAPI?
    let mediaCache: MediaCache
    let onSelect: () -> Void
    let onToggleCompose: () -> Void
    let onEdit: () -> Void
    let onQuote: () -> Void
    let onCopyShareLink: () -> Void
    let onTogglePublic: () -> Void
    let onExportMarkdown: () -> Void
    let onToggleChecklist: (Int) -> Void
    let onDelete: () -> Void
    let onTagTap: (String) -> Void
    let onAttachmentTap: ([Attachment], Int) -> Void

    @State private var hovering = false

    private var displayedContent: String {
        pendingEdit?.content ?? memo.content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Tight date + actions header
            HStack(spacing: 8) {
                if isSelectingForCompose {
                    Button(action: onToggleCompose) {
                        Image(systemName: isComposeChecked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundStyle(isComposeChecked ? Theme.accent : Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                }

                Text(AimoDateFormat.fullStamp(memo.createdAt))
                    .font(.system(size: 12, weight: .regular).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)

                if let pendingEdit {
                    PendingStatePill(state: pendingEdit.state, isEdit: true)
                }

                if memo.isPublic == true {
                    Image(systemName: "globe")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textTertiary)
                        .help("公开笔记")
                }

                if let score = memo.relevanceScore {
                    Text(String(format: "%.0f%%", score * 100))
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Theme.link)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Theme.accentSoft, in: Capsule())
                }

                Spacer()

                Menu {
                    Button("编辑笔记", action: onEdit)
                    Button("引用到新笔记", action: onQuote)
                    Button(isComposeChecked ? "移出组合写作" : "加入组合写作", action: onToggleCompose)
                    Divider()
                    Button(memo.isPublic == true ? "复制公开分享链接" : "设为公开并复制链接", action: onCopyShareLink)
                    Button(memo.isPublic == true ? "改为仅自己可见" : "设为公开笔记", action: onTogglePublic)
                    Button("复制正文") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(displayedContent, forType: .string)
                    }
                    Button("导出 Markdown", action: onExportMarkdown)
                    Divider()
                    Button("删除笔记", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? Theme.accent : Theme.textTertiary)
                        .frame(width: 26, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hovering || isSelected ? 1 : 0.65)
            }

            // Content preview (tightly paired under date, total line budget clamped, clickable checklists)
            if !displayedContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                MarkdownTextView(
                    markdown: displayedContent,
                    lineLimit: 6,
                    fontSize: 14,
                    lineSpacing: 4.5,
                    selectable: false,
                    onTagTap: onTagTap,
                    onToggleChecklist: pendingEdit == nil ? onToggleChecklist : nil
                )
            }

            // Attachments: inline playable audio pills + visual/file thumbnail strip
            if let attachments = memo.attachments, !attachments.isEmpty {
                let audioAtts = attachments.filter(\.isAudio)
                let nonAudioIndexed = attachments.enumerated().filter { !$0.element.isAudio }

                if !audioAtts.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(audioAtts) { att in
                            AudioAttachmentRow(attachment: att, api: api, mediaCache: mediaCache, compact: true)
                        }
                    }
                    .padding(.top, 4)
                }

                if !nonAudioIndexed.isEmpty {
                    AttachmentThumbStrip(
                        attachments: nonAudioIndexed.map(\.element),
                        api: api,
                        mediaCache: mediaCache,
                        onTap: { localIdx in
                            let originalIdx = nonAudioIndexed[localIdx].offset
                            onAttachmentTap(attachments, originalIdx)
                        }
                    )
                    .padding(.top, 4)
                }
            }

            // Quiet inline category + #tags footer (matching Harmony card aesthetic)
            let hasCategory = (categoryName?.isEmpty == false)
            let hasTags = (memo.tags?.isEmpty == false)
            let relCount = memo.relations?.count ?? 0
            if hasCategory || hasTags || relCount > 0 {
                HStack(spacing: 8) {
                    if let categoryName, !categoryName.isEmpty {
                        Text(categoryName)
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Theme.textTertiary)
                    }
                    if let tags = memo.tags, !tags.isEmpty {
                        HStack(spacing: 7) {
                            ForEach(tags.prefix(5)) { tag in
                                Button {
                                    onTagTap(tag.name)
                                } label: {
                                    Text("#\(tag.name)")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.link)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Spacer()
                    if relCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "link")
                                .font(.system(size: 10.5))
                            Text("\(relCount)")
                                .font(.system(size: 11).monospacedDigit())
                        }
                        .foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(.top, 4)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Theme.accentSoft.opacity(0.65) : Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? Theme.accent.opacity(0.75) : (hovering ? Theme.border : Theme.hairline),
                    lineWidth: isSelected ? 1.5 : 1
                )
        )
        .shadow(color: isSelected ? .clear : Theme.cardShadow, radius: 6, y: 2)
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture {
            if isSelectingForCompose {
                onToggleCompose()
            } else {
                onSelect()
            }
        }
        .contextMenu {
            Button("编辑笔记", action: onEdit)
            Button("引用到新笔记", action: onQuote)
            Button(isComposeChecked ? "从组合写作移除" : "加入组合写作", action: onToggleCompose)
            Divider()
            Button(memo.isPublic == true ? "复制公开分享链接" : "设为公开并复制链接", action: onCopyShareLink)
            Button(memo.isPublic == true ? "改为仅自己可见" : "设为公开笔记", action: onTogglePublic)
            Button("复制正文") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(displayedContent, forType: .string)
            }
            Button("导出 Markdown", action: onExportMarkdown)
            Divider()
            Button("删除笔记", role: .destructive, action: onDelete)
        }
    }
}

struct PendingStatePill: View {
    let state: PendingSyncState
    var isEdit: Bool = false

    var body: some View {
        let (title, icon, fg, bg): (String, String, Color, Color) = switch state {
        case .queued:
            (isEdit ? "修改待同步" : "待同步", "icloud.and.arrow.up", Theme.warning, Theme.warningBg)
        case .syncing:
            ("同步中", "arrow.triangle.2.circlepath", Theme.link, Theme.accentSoft)
        case .uncertain:
            ("待核对", "exclamationmark.triangle", Theme.warning, Theme.warningBg)
        case .conflict:
            ("版本冲突", "exclamationmark.octagon", Theme.danger, Theme.dangerBg)
        case .failed:
            ("同步失败", "xmark.circle", Theme.danger, Theme.dangerBg)
        }
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(bg, in: Capsule())
    }
}

/// Inline card rendered directly at the top of the main memo feed for locally-queued notes.
struct PendingMemoCardRow: View {
    let item: PendingSyncItem
    let categoryName: String?
    let isSelected: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onRetry: () -> Void
    let onDiscard: () -> Void

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(AimoDateFormat.fullStamp(item.createdAt))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Theme.textTertiary)

                PendingStatePill(state: item.state, isEdit: false)

                Spacer()

                if item.state != .syncing {
                    Button(action: onEdit) {
                        Image(systemName: "pencil")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help("编辑待同步笔记")

                    Button {
                        onRetry()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.link)
                            .frame(width: 24, height: 22)
                    }
                    .buttonStyle(.plain)
                    .help(item.state == .uncertain ? "确认重发" : "立即同步")
                } else {
                    ProgressView().controlSize(.mini)
                }
            }

            let trimmed = item.content.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                MarkdownTextView(
                    markdown: item.content,
                    lineLimit: 6,
                    fontSize: 14,
                    lineSpacing: 4.5,
                    selectable: false
                )
            } else {
                Text("（纯附件笔记）")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.textTertiary)
            }

            if !item.localAttachments.isEmpty || !item.existingAttachments.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "paperclip")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.link)
                    Text("含 \(item.localAttachments.count + item.existingAttachments.count) 个附件")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.top, 2)
            }

            HStack(spacing: 8) {
                if let categoryName, !categoryName.isEmpty {
                    Text(categoryName)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                }
                if !item.tags.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(item.tags.prefix(5), id: \.self) { tag in
                            Text("#\(tag)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.link)
                        }
                    }
                }
                Spacer()
                if !item.hint.isEmpty {
                    Text(item.hint)
                        .font(.system(size: 11))
                        .foregroundStyle(item.state == .failed || item.state == .uncertain ? Theme.warning : Theme.textTertiary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isSelected ? Theme.accentSoft.opacity(0.65) : Theme.surface,
            in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(
                    isSelected ? Theme.accent.opacity(0.75) : Theme.warning.opacity(hovering ? 0.55 : 0.35),
                    style: StrokeStyle(lineWidth: isSelected ? 1.5 : 1, dash: isSelected ? [] : [5, 3])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            if item.state != .syncing {
                Button("编辑笔记", action: onEdit)
                Button(item.state == .uncertain ? "确认并重新发送" : "立即同步", action: onRetry)
                Divider()
                Button("放弃此条待同步笔记", role: .destructive, action: onDiscard)
            }
        }
    }
}

struct AttachmentThumbStrip: View {
    let attachments: [Attachment]
    let api: AimoAPI?
    let mediaCache: MediaCache
    let onTap: (Int) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(attachments.enumerated()), id: \.element.id) { index, item in
                    Button {
                        onTap(index)
                    } label: {
                        if item.isImage {
                            CachedImageThumb(attachment: item, api: api, mediaCache: mediaCache)
                                .frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                        } else {
                            HStack(spacing: 7) {
                                Image(systemName: iconFor(item))
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(Theme.link)
                                    .frame(width: 28, height: 28)
                                    .background(Theme.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.filename)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(Theme.textPrimary)
                                        .lineLimit(1)
                                    Text(AimoDateFormat.fileSize(item.size))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Theme.textTertiary)
                                }
                                .frame(maxWidth: 132, alignment: .leading)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func iconFor(_ att: Attachment) -> String {
        if att.isVideo { return "film" }
        if att.isAudio { return "waveform" }
        if att.isPDF { return "doc.richtext" }
        return "paperclip"
    }
}

struct CachedImageThumb: View {
    let attachment: Attachment
    let api: AimoAPI?
    let mediaCache: MediaCache
    @State private var image: NSImage?

    init(attachment: Attachment, api: AimoAPI?, mediaCache: MediaCache) {
        self.attachment = attachment
        self.api = api
        self.mediaCache = mediaCache
        self._image = State(initialValue: ImageThumbnailCache.shared.cachedImage(for: attachment.attachmentId))
    }

    var body: some View {
        ZStack {
            Theme.subtleSurface
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 18))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .task(id: attachment.attachmentId) {
            if let cached = ImageThumbnailCache.shared.cachedImage(for: attachment.attachmentId) {
                image = cached
                return
            }
            guard let api, let url = await mediaCache.fetchImageFileURL(for: attachment, api: api) else { return }
            let thumb = await ImageThumbnailCache.shared.downsample(
                url: url,
                cacheKey: attachment.attachmentId,
                maxPixelSize: 228
            )
            if !Task.isCancelled, let thumb {
                image = thumb
            }
        }
    }
}

/// Horizontal wrapping layout for tags & pills.
/// Reports `proposal.width` when constrained (or full `maxRowWidth` when unconstrained)
/// so `placeSubviews` always wraps with the exact same width measured in `sizeThatFits`.
struct FlowWrapLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let limit = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > limit + 0.5 {
                maxRowWidth = max(maxRowWidth, x - spacing)
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        if x > 0 {
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let finalWidth = limit.isFinite ? limit : maxRowWidth
        return CGSize(width: finalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX + 0.5 {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
