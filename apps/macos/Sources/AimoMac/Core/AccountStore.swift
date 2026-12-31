import CryptoKit
import Foundation

/// Per-account isolated storage with atomic writes (write temp -> fsync -> rename).
final class AccountStore: @unchecked Sendable {
    static let maxCachedMemos = 100
    static let maxPendingItems = 50
    static let maxPendingBytes: Int64 = 256 * 1024 * 1024

    let rootDirectory: URL
    private let fm = FileManager.default
    private let cacheQueue = DispatchQueue(label: "plus.aimo.notes.mac.cache-io", qos: .utility)
    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    init(baseDirectory: URL? = nil, origin: String, uid: String) {
        let appSupport = baseDirectory
            ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("plus.aimo.notes.mac", isDirectory: true)
        let scopeHash = Self.scopeHash(origin: origin, uid: uid)
        self.rootDirectory = appSupport
            .appendingPathComponent("accounts", isDirectory: true)
            .appendingPathComponent(scopeHash, isDirectory: true)
    }

    static func scopeHash(origin: String, uid: String) -> String {
        let raw = "\(origin.lowercased())|\(uid)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    var draftsDirectory: URL { rootDirectory.appendingPathComponent("drafts", isDirectory: true) }
    var pendingAttachmentsDirectory: URL {
        rootDirectory.appendingPathComponent("pending-attachments", isDirectory: true)
    }
    private var recentMemosURL: URL { rootDirectory.appendingPathComponent("recent-memos.json") }
    private var taxonomyURL: URL { rootDirectory.appendingPathComponent("taxonomy.json") }
    private var activityURL: URL { rootDirectory.appendingPathComponent("activity.json") }
    private var pendingQueueURL: URL { rootDirectory.appendingPathComponent("pending-queue.json") }
    private var widgetSnapshotURL: URL { rootDirectory.appendingPathComponent("widget-snapshot.json") }
    private var widgetDraftURL: URL { rootDirectory.appendingPathComponent("widget-draft.txt") }

    private struct TaxonomyCache: Codable {
        let categories: [Category]
        let tags: [Tag]
    }

    // MARK: - Atomic IO

    func ensureDirectories() throws {
        try fm.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: draftsDirectory, withIntermediateDirectories: true)
        try fm.createDirectory(at: pendingAttachmentsDirectory, withIntermediateDirectories: true)
    }

    func writeAtomic(_ data: Data, to destination: URL) throws {
        try ensureDirectories()
        let tempURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        var moved = false
        defer {
            if !moved {
                try? fm.removeItem(at: tempURL)
            }
        }
        guard fm.createFile(atPath: tempURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw AimoError.storage("无法创建本机临时文件，请检查磁盘空间。")
        }
        let handle = try FileHandle(forWritingTo: tempURL)
        do {
            try handle.write(contentsOf: data)
            try handle.synchronize()
            try handle.close()
        } catch {
            try? handle.close()
            throw AimoError.storage("无法安全写入本机缓存，请检查存储空间。")
        }
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destination)
        }
        moved = true
    }

    private func writeJSONAsync<T: Encodable & Sendable>(_ value: T, to url: URL) {
        cacheQueue.async { [weak self] in
            guard let self else { return }
            let enc = JSONEncoder()
            enc.outputFormatting = [.sortedKeys]
            guard let data = try? enc.encode(value) else { return }
            try? self.writeAtomicFast(data, to: url)
        }
    }

    /// Atomic replace without synchronous fsync — ideal for rebuildable caches off the main thread.
    private func writeAtomicFast(_ data: Data, to destination: URL) throws {
        try ensureDirectories()
        let tempURL = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tempURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: destination)
        }
    }

    private func writeJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try encoder.encode(value)
        try writeAtomic(data, to: url)
    }

    private func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    // MARK: - Recent Memos & Taxonomy

    func loadRecentMemos() -> [Memo] {
        readJSON([Memo].self, from: recentMemosURL) ?? []
    }

    func saveRecentMemos(_ memos: [Memo]) {
        let slice = Array(memos.prefix(Self.maxCachedMemos))
        writeJSONAsync(slice, to: recentMemosURL)
    }

    func loadTaxonomy() -> (categories: [Category], tags: [Tag]) {
        guard let cached = readJSON(TaxonomyCache.self, from: taxonomyURL) else {
            return ([], [])
        }
        return (cached.categories, cached.tags)
    }

    func saveTaxonomy(categories: [Category], tags: [Tag]) {
        writeJSONAsync(TaxonomyCache(categories: categories, tags: tags), to: taxonomyURL)
    }

    func loadActivityStats() -> ActivityStats? {
        readJSON(ActivityStats.self, from: activityURL)
    }

    func saveActivityStats(_ stats: ActivityStats) {
        writeJSONAsync(stats, to: activityURL)
    }

    // MARK: - Drafts

    private func draftURL(for key: String) -> URL {
        let safe = key.replacingOccurrences(of: #"[^A-Za-z0-9._-]"#, with: "_", options: .regularExpression)
        return draftsDirectory.appendingPathComponent("\(safe).json")
    }

    func loadDraft(key: String) -> MemoDraft? {
        readJSON(MemoDraft.self, from: draftURL(for: key))
    }

    func saveDraft(_ draft: MemoDraft) throws {
        try writeJSON(draft, to: draftURL(for: draft.key))
    }

    func deleteDraft(key: String) {
        try? fm.removeItem(at: draftURL(for: key))
    }

    // MARK: - Pending Attachments

    func stageLocalFile(sourceURL: URL, filename: String, mimeType: String) throws -> LocalAttachmentDraft {
        try ensureDirectories()
        let values = try sourceURL.resourceValues(forKeys: [.fileSizeKey])
        let size = Int64(values.fileSize ?? 0)
        let currentBytes = loadPendingQueue().reduce(Int64(0)) { $0 + $1.totalPendingBytes }
        guard currentBytes + size <= Self.maxPendingBytes else {
            throw AimoError.storage("待同步附件总大小已达到 256 MB 上限，请先联网同步后再添加。")
        }

        let id = UUID().uuidString.lowercased()
        let ext = (filename as NSString).pathExtension
        let storedName = ext.isEmpty ? id : "\(id).\(ext)"
        let destURL = pendingAttachmentsDirectory.appendingPathComponent(storedName)
        let rawData = try Data(contentsOf: sourceURL)
        try writeAtomic(rawData, to: destURL)
        return LocalAttachmentDraft(
            id: id,
            clientRequestId: "mac-file-\(id)",
            filename: filename,
            mimeType: mimeType,
            size: Int64(rawData.count),
            storedName: storedName,
            uploadedAttachment: nil
        )
    }

    func stageLocalData(_ data: Data, filename: String, mimeType: String) throws -> LocalAttachmentDraft {
        try ensureDirectories()
        let currentBytes = loadPendingQueue().reduce(Int64(0)) { $0 + $1.totalPendingBytes }
        guard currentBytes + Int64(data.count) <= Self.maxPendingBytes else {
            throw AimoError.storage("待同步附件总大小已达到 256 MB 上限，请先联网同步后再添加。")
        }
        let id = UUID().uuidString.lowercased()
        let ext = (filename as NSString).pathExtension
        let storedName = ext.isEmpty ? id : "\(id).\(ext)"
        let destURL = pendingAttachmentsDirectory.appendingPathComponent(storedName)
        try writeAtomic(data, to: destURL)
        return LocalAttachmentDraft(
            id: id,
            clientRequestId: "mac-file-\(id)",
            filename: filename,
            mimeType: mimeType,
            size: Int64(data.count),
            storedName: storedName,
            uploadedAttachment: nil
        )
    }

    func localAttachmentURL(for draft: LocalAttachmentDraft) -> URL {
        pendingAttachmentsDirectory.appendingPathComponent(draft.storedName)
    }

    func removeLocalAttachment(_ draft: LocalAttachmentDraft) {
        try? fm.removeItem(at: localAttachmentURL(for: draft))
    }

    // MARK: - Pending Sync Queue

    func loadPendingQueue() -> [PendingSyncItem] {
        readJSON([PendingSyncItem].self, from: pendingQueueURL) ?? []
    }

    func savePendingQueue(_ items: [PendingSyncItem], durable: Bool = true) throws {
        if durable {
            try writeJSON(items, to: pendingQueueURL)
        } else {
            let data = try encoder.encode(items)
            try writeAtomicFast(data, to: pendingQueueURL)
        }
    }

    // MARK: - Widget Cache & Quick Draft

    func loadWidgetSnapshot() -> WidgetSnapshot? {
        readJSON(WidgetSnapshot.self, from: widgetSnapshotURL)
    }

    func saveWidgetSnapshot(_ snapshot: WidgetSnapshot) {
        writeJSONAsync(snapshot, to: widgetSnapshotURL)
    }

    func loadWidgetDraft() -> String {
        (try? String(contentsOf: widgetDraftURL, encoding: .utf8)) ?? ""
    }

    func saveWidgetDraft(_ text: String) {
        let url = widgetDraftURL
        cacheQueue.async { [weak self] in
            guard let self else { return }
            if text.isEmpty {
                try? self.fm.removeItem(at: url)
            } else {
                try? self.writeAtomicFast(Data(text.utf8), to: url)
            }
        }
    }

    func clearCachesOnly() {
        try? fm.removeItem(at: recentMemosURL)
        try? fm.removeItem(at: taxonomyURL)
        try? fm.removeItem(at: activityURL)
        try? fm.removeItem(at: widgetSnapshotURL)
    }
}
