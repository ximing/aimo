import AppKit
import SwiftUI

/// Refined native Markdown renderer with cached block & inline parsing, static regex,
/// total-line-budget card clamping (prevents tall multi-block cards from blowing up list height),
/// interactive clickable checklists, and clickable `#tag` links.
struct MarkdownTextView: View {
    let markdown: String
    var lineLimit: Int? = nil
    var fontSize: CGFloat = 14.5
    var lineSpacing: CGFloat = 5
    var selectable: Bool = true
    var onTagTap: ((String) -> Void)? = nil
    var onToggleChecklist: ((Int) -> Void)? = nil

    private struct RenderEntry: Identifiable {
        let id: Int
        let block: MarkdownBlock
        let checklistIndex: Int?
        let blockLineLimit: Int?
    }

    private func buildEntries(from blocks: [MarkdownBlock]) -> [RenderEntry] {
        var checklistCounter = 0
        if let totalBudget = lineLimit {
            var remaining = max(1, totalBudget)
            var result: [RenderEntry] = []
            for (offset, block) in blocks.enumerated() {
                guard remaining > 0 else { break }
                let chkIdx: Int?
                if case .checklist = block {
                    chkIdx = checklistCounter
                    checklistCounter += 1
                } else {
                    chkIdx = nil
                }
                let est = MarkdownParser.estimatedLineCount(for: block)
                let cap = min(remaining, max(1, est))
                result.append(RenderEntry(id: offset, block: block, checklistIndex: chkIdx, blockLineLimit: cap))
                remaining -= cap
            }
            return result
        }

        return blocks.enumerated().map { offset, block in
            let chkIdx: Int?
            if case .checklist = block {
                chkIdx = checklistCounter
                checklistCounter += 1
            } else {
                chkIdx = nil
            }
            return RenderEntry(id: offset, block: block, checklistIndex: chkIdx, blockLineLimit: nil)
        }
    }

    var body: some View {
        let source = lineLimit.map { MarkdownParser.previewSnippet(markdown, maxLines: max($0 * 2 + 4, 14)) } ?? markdown
        let blocks = MarkdownParser.cachedBlocks(for: source)
        let entries = buildEntries(from: blocks)

        VStack(alignment: .leading, spacing: fontSize >= 15 ? 9 : 6) {
            ForEach(entries) { entry in
                blockView(entry.block, checklistIndex: entry.checklistIndex, cap: entry.blockLineLimit)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(Theme.link)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "aimotag", let tag = url.host?.removingPercentEncoding {
                onTagTap?(tag)
                return .handled
            }
            if url.scheme == "http" || url.scheme == "https" || url.scheme == "mailto" {
                NSWorkspace.shared.open(url)
                return .handled
            }
            return .discarded
        })
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, checklistIndex: Int?, cap: Int?) -> some View {
        switch block {
        case .heading(let level, let text):
            selectableText(MarkdownParser.cachedInlineAttributed(text))
                .font(.system(size: level == 1 ? fontSize + 5 : (level == 2 ? fontSize + 2.5 : fontSize + 1), weight: .semibold))
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(3)
                .lineLimit(cap)

        case .codeBlock(let language, let code):
            VStack(alignment: .leading, spacing: 5) {
                if !language.isEmpty {
                    Text(language)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    selectableText(AttributedString(code))
                        .font(.system(size: max(12, fontSize - 1.5), design: .monospaced))
                        .foregroundStyle(Theme.textPrimary)
                        .lineSpacing(3)
                        .lineLimit(cap)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.subtleSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.accent.opacity(0.6))
                    .frame(width: 3)
                selectableText(MarkdownParser.cachedInlineAttributed(text))
                    .font(.system(size: fontSize))
                    .foregroundStyle(Theme.textSecondary)
                    .lineSpacing(lineSpacing)
                    .lineLimit(cap)
            }
            .padding(.vertical, 2)

        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle()
                    .fill(Theme.accent.opacity(0.8))
                    .frame(width: 4.5, height: 4.5)
                    .offset(y: -2)
                selectableText(MarkdownParser.cachedInlineAttributed(text))
                    .font(.system(size: fontSize))
                    .foregroundStyle(Theme.textPrimary)
                    .lineSpacing(lineSpacing)
                    .lineLimit(cap)
            }

        case .checklist(let checked, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let onToggleChecklist, let checklistIndex {
                    Button {
                        onToggleChecklist(checklistIndex)
                    } label: {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: fontSize))
                            .foregroundStyle(checked ? Theme.accent : Theme.textTertiary)
                    }
                    .buttonStyle(.plain)
                    .help(checked ? "标记为未完成" : "标记为已完成")
                } else {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: fontSize))
                        .foregroundStyle(checked ? Theme.accent : Theme.textTertiary)
                }
                selectableText(MarkdownParser.cachedInlineAttributed(text))
                    .font(.system(size: fontSize))
                    .strikethrough(checked, color: Theme.textTertiary)
                    .foregroundStyle(checked ? Theme.textTertiary : Theme.textPrimary)
                    .lineSpacing(lineSpacing)
                    .lineLimit(cap)
            }

        case .paragraph(let text):
            selectableText(MarkdownParser.cachedInlineAttributed(text))
                .font(.system(size: fontSize))
                .foregroundStyle(Theme.textPrimary)
                .lineSpacing(lineSpacing)
                .lineLimit(cap)
        }
    }

    @ViewBuilder
    private func selectableText(_ attributed: AttributedString) -> some View {
        if selectable {
            Text(attributed).textSelection(.enabled)
        } else {
            Text(attributed)
        }
    }
}

enum MarkdownBlock: Equatable {
    case heading(Int, String)
    case codeBlock(String, String)
    case quote(String)
    case bullet(String)
    case checklist(Bool, String)
    case paragraph(String)
}

private final class CachedBlocksBox: NSObject {
    let blocks: [MarkdownBlock]
    init(_ blocks: [MarkdownBlock]) { self.blocks = blocks }
}

private final class CachedAttributedBox: NSObject {
    let value: AttributedString
    init(_ value: AttributedString) { self.value = value }
}

enum MarkdownParser {
    private static let hashtagRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(^|[\s])#([\p{L}\p{N}_\-/]{1,32})"#
    )

    private static let blockCache: NSCache<NSString, CachedBlocksBox> = {
        let c = NSCache<NSString, CachedBlocksBox>()
        c.countLimit = 400
        return c
    }()

    private static let inlineCache: NSCache<NSString, CachedAttributedBox> = {
        let c = NSCache<NSString, CachedAttributedBox>()
        c.countLimit = 800
        return c
    }()

    static func estimatedLineCount(for block: MarkdownBlock) -> Int {
        switch block {
        case .heading(_, let text):
            return max(1, (text.count + 24) / 25)
        case .codeBlock(_, let code):
            return min(4, max(2, code.components(separatedBy: "\n").count))
        case .quote(let text), .bullet(let text), .checklist(_, let text):
            return max(1, (text.count + 32) / 33)
        case .paragraph(let text):
            let hardLines = text.components(separatedBy: "\n")
            return hardLines.reduce(0) { $0 + max(1, ($1.count + 34) / 35) }
        }
    }

    /// Toggles the `checklistIndex`-th Markdown task item (`- [ ] ` <-> `- [x] `) outside code fences.
    static func togglingChecklistItem(in content: String, at checklistIndex: Int) -> String? {
        guard checklistIndex >= 0 else { return nil }
        let useCRLF = content.contains("\r\n")
        let normalized = content.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        var inCode = false
        var seen = 0

        for idx in lines.indices {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            guard !inCode else { continue }
            if trimmed.hasPrefix("- [ ] ") || trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                if seen == checklistIndex {
                    if let range = lines[idx].range(of: "- [ ] ") {
                        lines[idx].replaceSubrange(range, with: "- [x] ")
                    } else if let range = lines[idx].range(of: "- [x] ") {
                        lines[idx].replaceSubrange(range, with: "- [ ] ")
                    } else if let range = lines[idx].range(of: "- [X] ") {
                        lines[idx].replaceSubrange(range, with: "- [ ] ")
                    }
                    let joined = lines.joined(separator: useCRLF ? "\r\n" : "\n")
                    return joined
                }
                seen += 1
            }
        }
        return nil
    }

    static func previewSnippet(_ text: String, maxLines: Int = 16, maxChars: Int = 1200) -> String {
        guard text.count > maxChars || text.contains("\n") else { return text }
        var linesCollected = 0
        var endIndex = text.startIndex
        var charCount = 0
        while endIndex < text.endIndex && charCount < maxChars {
            let ch = text[endIndex]
            if ch == "\n" {
                linesCollected += 1
                if linesCollected >= maxLines { break }
            }
            endIndex = text.index(after: endIndex)
            charCount += 1
        }
        return endIndex == text.endIndex ? text : String(text[..<endIndex])
    }

    static func cachedBlocks(for text: String) -> [MarkdownBlock] {
        let key = text as NSString
        if let hit = blockCache.object(forKey: key) {
            return hit.blocks
        }
        let parsed = parseBlocks(text)
        blockCache.setObject(CachedBlocksBox(parsed), forKey: key)
        return parsed
    }

    static func cachedInlineAttributed(_ raw: String) -> AttributedString {
        let key = raw as NSString
        if let hit = inlineCache.object(forKey: key) {
            return hit.value
        }
        let processed = linkifyHashtags(raw)
        let result: AttributedString
        if let parsed = try? AttributedString(
            markdown: processed,
            options: AttributedString.MarkdownParsingOptions(
                allowsExtendedAttributes: false,
                interpretedSyntax: .inlineOnlyPreservingWhitespace,
                failurePolicy: .returnPartiallyParsedIfPossible
            )
        ) {
            result = parsed
        } else {
            result = AttributedString(raw)
        }
        inlineCache.setObject(CachedAttributedBox(result), forKey: key)
        return result
    }

    static func parseBlocks(_ text: String) -> [MarkdownBlock] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var blocks: [MarkdownBlock] = []
        var paragraphBuffer: [String] = []
        var inCode = false
        var codeLang = ""
        var codeBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            blocks.append(.paragraph(paragraphBuffer.joined(separator: "\n")))
            paragraphBuffer.removeAll()
        }

        for line in lines {
            if inCode {
                if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    blocks.append(.codeBlock(codeLang, codeBuffer.joined(separator: "\n")))
                    codeLang = ""
                    codeBuffer.removeAll()
                    inCode = false
                } else {
                    codeBuffer.append(line)
                }
                continue
            }

            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                flushParagraph()
                inCode = true
                codeLang = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                continue
            }
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }
            if trimmed.hasPrefix("### ") {
                flushParagraph()
                blocks.append(.heading(3, String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                flushParagraph()
                blocks.append(.heading(2, String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                flushParagraph()
                blocks.append(.heading(1, String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                blocks.append(.quote(String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- [x] ") || trimmed.hasPrefix("- [X] ") {
                flushParagraph()
                blocks.append(.checklist(true, String(trimmed.dropFirst(6))))
            } else if trimmed.hasPrefix("- [ ] ") {
                flushParagraph()
                blocks.append(.checklist(false, String(trimmed.dropFirst(6))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                blocks.append(.bullet(String(trimmed.dropFirst(2))))
            } else {
                paragraphBuffer.append(line)
            }
        }

        if inCode {
            blocks.append(.codeBlock(codeLang, codeBuffer.joined(separator: "\n")))
        } else {
            flushParagraph()
        }
        return blocks
    }

    static func linkifyHashtags(_ raw: String) -> String {
        guard raw.contains("#"), let regex = hashtagRegex else {
            return raw
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return raw }
        var out = raw
        for m in matches.reversed() {
            guard m.numberOfRanges >= 3,
                  let prefixRange = Range(m.range(at: 1), in: out),
                  let tagRange = Range(m.range(at: 2), in: out),
                  let fullRange = Range(m.range(at: 0), in: out)
            else { continue }
            let prefix = String(out[prefixRange])
            let tag = String(out[tagRange])
            let encoded = tag.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? tag
            out.replaceSubrange(fullRange, with: "\(prefix)[#\(tag)](aimotag://\(encoded))")
        }
        return out
    }
}
