import Foundation

// MARK: - Auth & User

struct UserInfo: Codable, Equatable, Sendable {
    let uid: String
    var email: String?
    var nickname: String?
    var avatar: String?

    var displayName: String {
        if let nick = nickname?.trimmingCharacters(in: .whitespacesAndNewlines), !nick.isEmpty {
            return nick
        }
        if let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
            return email
        }
        return uid
    }
}

struct StoredSession: Codable, Equatable, Sendable {
    let origin: String
    let token: String
    var user: UserInfo
}

struct LoginResponse: Codable, Equatable, Sendable {
    let token: String
    let user: UserInfo
}

struct OidcStatus: Codable, Equatable, Sendable {
    let enabled: Bool
}

struct OidcAccount: Codable, Equatable, Sendable {
    let enabled: Bool
    let linked: Bool
    let hasPassword: Bool
}

// MARK: - Taxonomy & Attachments

struct Category: Codable, Equatable, Identifiable, Hashable, Sendable {
    let categoryId: String
    let uid: String?
    var name: String
    var color: String?
    let createdAt: Int64?
    let updatedAt: Int64?

    var id: String { categoryId }
}

struct Tag: Codable, Equatable, Identifiable, Hashable, Sendable {
    let tagId: String
    var name: String
    var color: String?
    var usageCount: Int?

    var id: String { tagId }
}

struct MediaProperties: Codable, Equatable, Hashable, Sendable {
    var duration: Double?
    var width: Double?
    var height: Double?
    var coverUrl: String?
    var transcript: String?
    var transcriptionStatus: String?
}

struct Attachment: Codable, Equatable, Identifiable, Hashable, Sendable {
    let attachmentId: String
    let filename: String
    let url: String
    let type: String
    let size: Int64
    let createdAt: Int64
    var coverUrl: String?
    var properties: MediaProperties?

    var id: String { attachmentId }
    var isImage: Bool { type.lowercased().hasPrefix("image/") }
    var isVideo: Bool { type.lowercased().hasPrefix("video/") }
    var isAudio: Bool { type.lowercased().hasPrefix("audio/") }
    var isPDF: Bool { type.lowercased() == "application/pdf" || filename.lowercased().hasSuffix(".pdf") }
}

struct MemoLocation: Codable, Equatable, Hashable, Sendable {
    var name: String?
    var address: String?
    var country: String?
    var province: String?
    var city: String?
    var district: String?
    var latitude: Double?
    var longitude: Double?
    var coordinateType: String?
    var source: String?

    var displayLabel: String? {
        let parts = [name, city, address].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.first
    }
}

// MARK: - Memos

struct Memo: Codable, Equatable, Identifiable, Hashable, Sendable {
    let memoId: String
    let uid: String
    var content: String
    var type: String
    var categoryId: String?
    var attachments: [Attachment]?
    var tags: [Tag]?
    var tagIds: [String]?
    var relations: [Memo]?
    var isPublic: Bool?
    var createdAt: Int64
    var updatedAt: Int64
    var deletedAt: Int64?
    var source: String?
    var location: MemoLocation?
    var relevanceScore: Double?

    var id: String { memoId }

    var plainSummary: String {
        let stripped = content
            .replacingOccurrences(of: #"!\[[^\]]*\]\([^\)]*\)"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]*\)"#, with: "$1", options: .regularExpression)
            .replacingOccurrences(of: #"[*_`#>]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !stripped.isEmpty { return stripped }
        if let first = attachments?.first { return "[附件] \(first.filename)" }
        return "空白笔记"
    }

    var firstLineTitle: String {
        let line = content
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        if !line.isEmpty { return line }
        return attachments?.first?.filename ?? "附件笔记"
    }
}

struct Pagination: Codable, Equatable, Sendable {
    let total: Int
    let page: Int
    let limit: Int
    let totalPages: Int
}

struct PaginatedMemos: Codable, Equatable, Sendable {
    let items: [Memo]
    let pagination: Pagination
}

struct TrashListResponse: Codable, Equatable, Sendable {
    let list: [Memo]
    let total: Int
    let page: Int
    let pageSize: Int
    let totalPages: Int
}

struct PollMemosResponse: Codable, Equatable, Sendable {
    let hasNew: Bool
    let items: [Memo]
    let count: Int
}

// MARK: - Insights

struct ActivityStatsItem: Codable, Equatable, Identifiable, Sendable {
    let date: String
    let count: Int
    var id: String { date }
}

struct ActivityStats: Codable, Equatable, Sendable {
    let items: [ActivityStatsItem]
    let startDate: String
    let endDate: String
}

struct OnThisDayItem: Codable, Equatable, Identifiable, Sendable {
    let memoId: String
    let content: String
    let createdAt: Int64
    let year: Int
    var id: String { memoId }
}

struct OnThisDayResponse: Codable, Equatable, Sendable {
    let items: [OnThisDayItem]
    let total: Int
    let todayMonthDay: String
    let dueCount: Int?
}

struct DailyRecommendationsResponse: Codable, Equatable, Sendable {
    let items: [Memo]
    let total: Int
}

// MARK: - Spaced Repetition

struct SRSettings: Codable, Equatable, Sendable {
    var srEnabled: Bool
    var srDailyLimit: Int
}

struct SRCardMemo: Codable, Equatable, Sendable {
    let id: String
    let title: String
    let content: String
}

struct SRCard: Codable, Equatable, Identifiable, Sendable {
    let cardId: String
    let memoId: String
    let memo: SRCardMemo
    let easeFactor: Double
    let interval: Int
    let repetitions: Int
    let lapseCount: Int
    let nextReviewAt: String

    var id: String { cardId }
}

struct SRDueResponse: Codable, Equatable, Sendable {
    let cards: [SRCard]
    let totalDue: Int
    let dailyLimit: Int
}

struct SRStatsResponse: Codable, Equatable, Sendable {
    let totalCards: Int
}

enum SRReviewQuality: String, CaseIterable, Identifiable, Sendable {
    case forgot
    case fuzzy
    case remembered
    case mastered
    case skip

    var id: String { rawValue }

    var label: String {
        switch self {
        case .forgot: "忘记"
        case .fuzzy: "模糊"
        case .remembered: "记住"
        case .mastered: "掌握"
        case .skip: "跳过"
        }
    }

    var shortcutHint: String {
        switch self {
        case .forgot: "1"
        case .fuzzy: "2"
        case .remembered: "3"
        case .mastered: "4"
        case .skip: "S"
        }
    }
}

// MARK: - AI & Filters

struct GenerateTagsResponse: Codable, Equatable, Sendable {
    let tags: [String]
}

struct ComposeMemosResponse: Codable, Equatable, Sendable {
    let draft: String
}

struct OcrParseResponse: Codable, Equatable, Sendable {
    let texts: [String]
}

struct ASRTranscriptItem: Codable, Equatable, Sendable {
    let text: String
}

struct ASRFileResult: Codable, Equatable, Sendable {
    let file_url: String?
    let transcripts: [ASRTranscriptItem]?
}

struct ASRResultResponse: Codable, Equatable, Sendable {
    let results: [ASRFileResult]?
    let status: String?
}

enum MemoSortField: String, CaseIterable, Identifiable, Codable, Sendable {
    case createdAt
    case updatedAt

    var id: String { rawValue }
    var label: String { self == .createdAt ? "创建时间" : "更新时间" }
}

enum SortOrder: String, CaseIterable, Identifiable, Codable, Sendable {
    case desc
    case asc

    var id: String { rawValue }
    var label: String { self == .desc ? "最新优先" : "最早优先" }
}

struct MemoFilter: Equatable, Sendable {
    var search: String = ""
    var semanticSearch: Bool = false
    var categoryId: String? = nil // "__uncategorized__" means no category
    var tagNames: [String] = []
    var startDate: Date? = nil
    var endDate: Date? = nil
    var sortBy: MemoSortField = .createdAt
    var sortOrder: SortOrder = .desc

    static let uncategorizedSentinel = "__uncategorized__"

    var isDefaultUnfilteredNewest: Bool {
        search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !semanticSearch
            && categoryId == nil
            && tagNames.isEmpty
            && startDate == nil
            && endDate == nil
            && sortOrder == .desc
    }

    var hasActiveFilters: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || categoryId != nil
            || !tagNames.isEmpty
            || startDate != nil
            || endDate != nil
    }
}

// MARK: - Drafts, Offline Sync Queue & Widget Cache

struct LocalAttachmentDraft: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let clientRequestId: String
    let filename: String
    let mimeType: String
    let size: Int64
    /// Relative filename inside the account's pending-attachments directory.
    let storedName: String
    var uploadedAttachment: Attachment?
}

struct MemoDraft: Codable, Equatable, Sendable {
    /// "create" or "edit:<memoId>"
    let key: String
    var memoId: String?
    var content: String
    var categoryId: String?
    var tags: [String]
    var relationIds: [String]
    var isPublic: Bool
    var source: String? = nil
    var existingAttachments: [Attachment]
    var pendingAttachments: [LocalAttachmentDraft]
    var expectedUpdatedAt: Int64?
    var updatedAt: Int64

    var hasMeaningfulContent: Bool {
        !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !existingAttachments.isEmpty
            || !pendingAttachments.isEmpty
    }
}

enum PendingSyncState: String, Codable, Equatable, Sendable {
    case queued
    case syncing
    case uncertain
    case conflict
    case failed
}

struct PendingSyncItem: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let clientRequestId: String
    let mode: String // "create" | "edit"
    let targetMemoId: String?
    let expectedUpdatedAt: Int64?
    var content: String
    var categoryId: String?
    var tags: [String]
    var relationIds: [String]
    var isPublic: Bool
    var source: String? = nil
    var existingAttachments: [Attachment]
    var localAttachments: [LocalAttachmentDraft]
    var createdAt: Int64
    var state: PendingSyncState
    var hint: String
    var serverMemo: Memo?

    var totalPendingBytes: Int64 {
        localAttachments.reduce(0) { $0 + $1.size }
    }
}

struct WidgetReviewCard: Codable, Equatable, Identifiable, Sendable {
    let memoId: String
    let badge: String
    let dateText: String
    let snippet: String
    var id: String { memoId }
}

struct WidgetSnapshot: Codable, Equatable, Sendable {
    let dayKey: String
    let uid: String
    let dueCount: Int
    let cards: [WidgetReviewCard]
    let updatedAt: Int64
}

// MARK: - Composition Pure Logic (aligned with apps/web/src/pages/home/components/composition.ts)

enum CompositionLogic {
    static func moveSource(_ items: [Memo], from: Int, to: Int) -> [Memo] {
        guard from != to, from >= 0, to >= 0, from < items.count, to < items.count else { return items }
        var result = items
        let moved = result.remove(at: from)
        result.insert(moved, at: to)
        return result
    }

    static func sourceName(_ item: Memo) -> String {
        let first = item.content
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        if !first.isEmpty { return first }
        return item.attachments?.first?.filename ?? "附件笔记"
    }

    static func documentWithSources(text: String, sources: [Memo], origin: String) -> String {
        let cleanOrigin = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        let references = sources.enumerated().map { index, item -> String in
            let rawTitle = String(sourceName(item).prefix(48))
            let title = rawTitle.replacingOccurrences(of: #"[\r\n<>\[\]\\]"#, with: " ", options: .regularExpression)
            let encoded = item.memoId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? item.memoId
            let link = "\(cleanOrigin)/home?memo=\(encoded)&view=card"
            return "- [\(index + 1)] [\(title)](\(link))"
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
            + "\n\n## 参考笔记\n\n"
            + references.joined(separator: "\n")
    }

    static func remapReferences(_ text: String, numbers: [Int]) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"\[(\d+)\]"#) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        var output = text
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let wholeRange = Range(match.range(at: 0), in: output),
                  let digitRange = Range(match.range(at: 1), in: output),
                  let idx = Int(output[digitRange]),
                  idx >= 1, idx <= numbers.count
            else { continue }
            output.replaceSubrange(wholeRange, with: "[\(numbers[idx - 1])]")
        }
        return output
    }

    static func suggestedMarkdownFilename(for content: String) -> String {
        let firstLine = content.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let cleaned = firstLine
            .replacingOccurrences(of: #"[\\/:*?"<>|#]"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let stem = String(cleaned.prefix(42))
        return (stem.isEmpty ? "组合写作" : stem) + ".md"
    }
}

// MARK: - Single & Multi-Memo Markdown Export

enum MarkdownExportLogic {
    static func exportMemo(_ memo: Memo, categoryName: String?) -> String {
        var lines: [String] = ["---"]
        lines.append("id: \(memo.memoId)")
        lines.append("created: \(AimoDateFormat.fullStamp(memo.createdAt))")
        if memo.updatedAt != memo.createdAt {
            lines.append("updated: \(AimoDateFormat.fullStamp(memo.updatedAt))")
        }
        if let categoryName, !categoryName.isEmpty {
            lines.append("category: \(categoryName)")
        }
        if let tags = memo.tags, !tags.isEmpty {
            let joined = tags.map(\.name).joined(separator: ", ")
            lines.append("tags: [\(joined)]")
        }
        if let source = memo.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            lines.append("source: \(source)")
        }
        lines.append("public: \(memo.isPublic == true ? "true" : "false")")
        lines.append("---")
        lines.append("")

        let body = memo.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            lines.append(body)
        }

        if let attachments = memo.attachments, !attachments.isEmpty {
            lines.append("")
            lines.append("## 附件")
            for att in attachments {
                lines.append("- [\(att.filename)](\(att.url))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func exportMemos(_ memos: [Memo], categoryMap: [String: String]) -> String {
        guard !memos.isEmpty else { return "" }
        if memos.count == 1, let first = memos.first {
            let cat = first.categoryId.flatMap { categoryMap[$0] }
            return exportMemo(first, categoryName: cat)
        }
        var sections: [String] = [
            "# AIMO 笔记导出（共 \(memos.count) 条）",
            "",
            "> 导出时间：\(AimoDateFormat.fullStamp(Int64(Date().timeIntervalSince1970 * 1000)))",
        ]
        for (idx, memo) in memos.enumerated() {
            sections.append("")
            sections.append("---")
            sections.append("")
            var metaParts: [String] = [AimoDateFormat.fullStamp(memo.createdAt)]
            if let catId = memo.categoryId, let name = categoryMap[catId] {
                metaParts.append(name)
            }
            if let tags = memo.tags, !tags.isEmpty {
                metaParts.append(tags.map { "#\($0.name)" }.joined(separator: " "))
            }
            sections.append("## \(idx + 1). \(metaParts.joined(separator: " · "))")
            sections.append("")
            let body = memo.content.trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append(body.isEmpty ? "（纯附件笔记）" : body)
            if let source = memo.source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
                sections.append("")
                sections.append("来源：\(source)")
            }
            if let attachments = memo.attachments, !attachments.isEmpty {
                sections.append("")
                for att in attachments {
                    sections.append("- 附件：[\(att.filename)](\(att.url))")
                }
            }
        }
        return sections.joined(separator: "\n") + "\n"
    }

    static func suggestedFilename(for memos: [Memo]) -> String {
        if memos.count == 1, let first = memos.first {
            return CompositionLogic.suggestedMarkdownFilename(for: first.firstLineTitle)
        }
        return "aimo-export-\(AimoDateFormat.dayKey()).md"
    }
}
