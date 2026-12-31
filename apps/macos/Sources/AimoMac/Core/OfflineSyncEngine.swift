import Combine
import Foundation

/// Manages local drafts and the offline write queue with idempotency (`clientRequestId`)
/// and optimistic-concurrency conflict protection (`expectedUpdatedAt` -> HTTP 409).
@MainActor
final class OfflineSyncEngine: ObservableObject {
    static let uncertainHint = "请求可能已送达，请先核对云端。不会自动重发。"

    @Published private(set) var queue: [PendingSyncItem] = [] {
        didSet { rebuildPendingEditIndex() }
    }
    /// O(1) lookup of the latest pending edit per cloud memoId (avoids O(Q) linear scan per card).
    private(set) var pendingEditByMemoId: [String: PendingSyncItem] = [:]
    @Published private(set) var isSyncing: Bool = false
    @Published private(set) var lastSyncError: String?

    private func rebuildPendingEditIndex() {
        var map: [String: PendingSyncItem] = [:]
        for item in queue where item.mode == "edit" {
            if let targetId = item.targetMemoId, map[targetId] == nil {
                map[targetId] = item
            }
        }
        pendingEditByMemoId = map
    }

    private var store: AccountStore?
    private var apiProvider: (() -> AimoAPI?)?
    private var onMemoSynced: ((Memo, Bool) -> Void)?
    private var onSessionExpired: (() -> Void)?

    var activeCount: Int {
        queue.count
    }

    var conflictOrUncertainCount: Int {
        queue.filter { $0.state == .conflict || $0.state == .uncertain || $0.state == .failed }.count
    }

    func configure(
        store: AccountStore?,
        apiProvider: @escaping () -> AimoAPI?,
        onMemoSynced: @escaping (Memo, Bool) -> Void,
        onSessionExpired: @escaping () -> Void
    ) {
        self.store = store
        self.apiProvider = apiProvider
        self.onMemoSynced = onMemoSynced
        self.onSessionExpired = onSessionExpired
        self.lastSyncError = nil
        self.isSyncing = false
        if let store {
            // Reset any previously interrupted "syncing" items conservatively to uncertain
            // unless we know they never started; actually if a process died mid-sync, treat as uncertain.
            var loaded = store.loadPendingQueue()
            var changed = false
            for idx in loaded.indices where loaded[idx].state == .syncing {
                loaded[idx].state = .uncertain
                loaded[idx].hint = Self.uncertainHint
                changed = true
            }
            if changed {
                try? store.savePendingQueue(loaded)
            }
            self.queue = loaded
        } else {
            self.queue = []
        }
    }

    func reset() {
        store = nil
        queue = []
        isSyncing = false
        lastSyncError = nil
    }

    // MARK: - Enqueue

    @discardableResult
    func enqueueCreate(
        content: String,
        categoryId: String?,
        tags: [String],
        relationIds: [String],
        isPublic: Bool,
        source: String? = nil,
        existingAttachments: [Attachment] = [],
        localAttachments: [LocalAttachmentDraft] = []
    ) throws -> PendingSyncItem {
        guard let store else { throw AimoError.expired }
        guard queue.count < AccountStore.maxPendingItems else {
            throw AimoError.storage("待同步队列已满（最多 50 条），请先联网同步后再保存。")
        }
        let id = UUID().uuidString.lowercased()
        let item = PendingSyncItem(
            id: id,
            clientRequestId: "mac-memo-\(id)",
            mode: "create",
            targetMemoId: nil,
            expectedUpdatedAt: nil,
            content: content,
            categoryId: categoryId,
            tags: tags,
            relationIds: relationIds,
            isPublic: isPublic,
            source: source,
            existingAttachments: existingAttachments,
            localAttachments: localAttachments,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            state: .queued,
            hint: "等待同步",
            serverMemo: nil
        )
        queue.insert(item, at: 0)
        try store.savePendingQueue(queue)
        return item
    }

    @discardableResult
    func enqueueEdit(
        memo: Memo,
        content: String,
        categoryId: String?,
        tags: [String],
        relationIds: [String],
        isPublic: Bool,
        source: String? = nil,
        existingAttachments: [Attachment],
        localAttachments: [LocalAttachmentDraft]
    ) throws -> PendingSyncItem {
        guard let store else { throw AimoError.expired }
        guard queue.count < AccountStore.maxPendingItems else {
            throw AimoError.storage("待同步队列已满（最多 50 条），请先联网同步后再保存。")
        }
        let id = UUID().uuidString.lowercased()
        let item = PendingSyncItem(
            id: id,
            clientRequestId: "mac-edit-\(id)",
            mode: "edit",
            targetMemoId: memo.memoId,
            expectedUpdatedAt: memo.updatedAt,
            content: content,
            categoryId: categoryId,
            tags: tags,
            relationIds: relationIds,
            isPublic: isPublic,
            source: source,
            existingAttachments: existingAttachments,
            localAttachments: localAttachments,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            state: .queued,
            hint: "等待同步",
            serverMemo: nil
        )
        queue.insert(item, at: 0)
        try store.savePendingQueue(queue)
        return item
    }

    /// Edits an existing queued/failed/uncertain pending item in-place while preserving idempotency keys.
    @discardableResult
    func updatePendingItem(
        itemId: String,
        content: String,
        categoryId: String?,
        tags: [String],
        relationIds: [String],
        isPublic: Bool,
        source: String? = nil,
        existingAttachments: [Attachment],
        localAttachments: [LocalAttachmentDraft]
    ) throws -> PendingSyncItem {
        guard let store else { throw AimoError.expired }
        guard let idx = queue.firstIndex(where: { $0.id == itemId }) else {
            throw AimoError.missingResource("待同步条目已不存在或已完成同步。")
        }
        guard queue[idx].state != .syncing else {
            throw AimoError.storage("该条目正在同步中，请稍候。")
        }

        let previousLocal = queue[idx].localAttachments
        let keptIds = Set(localAttachments.map(\.id))
        for old in previousLocal where !keptIds.contains(old.id) {
            store.removeLocalAttachment(old)
        }

        queue[idx].content = content
        queue[idx].categoryId = categoryId
        queue[idx].tags = tags
        queue[idx].relationIds = relationIds
        queue[idx].isPublic = isPublic
        queue[idx].source = source
        queue[idx].existingAttachments = existingAttachments
        queue[idx].localAttachments = localAttachments
        if queue[idx].state != .conflict {
            queue[idx].state = .queued
            queue[idx].hint = "等待同步"
        }
        try store.savePendingQueue(queue)
        return queue[idx]
    }

    // MARK: - Sync Loop

    func syncQueued() async {
        guard !isSyncing, let store, let api = apiProvider?() else { return }
        isSyncing = true
        lastSyncError = nil
        defer { isSyncing = false }

        // Process oldest first (queue is newest-first for display)
        let candidateIds = queue.reversed()
            .filter { $0.state == .queued }
            .map(\.id)

        for itemId in candidateIds {
            guard self.store === store else { return } // Account switched mid-flight
            await processItem(id: itemId, api: api, store: store)
        }
    }

    /// Manually confirm retry for an `.uncertain` or `.failed` item after user verified cloud state.
    func manualRetry(itemId: String) async {
        guard let idx = queue.firstIndex(where: { $0.id == itemId }),
              let store, let api = apiProvider?()
        else { return }
        queue[idx].state = .queued
        queue[idx].hint = "等待同步"
        try? store.savePendingQueue(queue)
        await processItem(id: itemId, api: api, store: store)
    }

    /// Resolve a 409 edit conflict by saving the user's local revision as a brand-new private memo.
    func saveConflictAsNewPrivateMemo(itemId: String) async {
        guard let idx = queue.firstIndex(where: { $0.id == itemId }),
              let store, let api = apiProvider?()
        else { return }
        let old = queue[idx]
        let newId = UUID().uuidString.lowercased()
        let copy = PendingSyncItem(
            id: newId,
            clientRequestId: "mac-memo-\(newId)",
            mode: "create",
            targetMemoId: nil,
            expectedUpdatedAt: nil,
            content: old.content,
            categoryId: old.categoryId,
            tags: old.tags,
            relationIds: old.relationIds,
            isPublic: false,
            source: old.source,
            existingAttachments: old.existingAttachments,
            localAttachments: old.localAttachments,
            createdAt: Int64(Date().timeIntervalSince1970 * 1000),
            state: .queued,
            hint: "另存为私密新笔记中…",
            serverMemo: nil
        )
        queue[idx] = copy
        try? store.savePendingQueue(queue)
        await processItem(id: newId, api: api, store: store)
    }

    func discard(itemId: String) {
        guard let idx = queue.firstIndex(where: { $0.id == itemId }), let store else { return }
        let removed = queue.remove(at: idx)
        for att in removed.localAttachments {
            store.removeLocalAttachment(att)
        }
        try? store.savePendingQueue(queue)
    }

    private func processItem(id: String, api: AimoAPI, store: AccountStore) async {
        guard let idx = queue.firstIndex(where: { $0.id == id }) else { return }
        queue[idx].state = .syncing
        queue[idx].hint = "正在同步…"
        // Transient in-flight marker uses fast atomic replace without blocking MainActor on fsync
        try? store.savePendingQueue(queue, durable: false)

        do {
            // 1. Upload any staged local attachments first (with stable clientRequestId per attachment)
            var current = queue[idx]
            var attachmentIds = current.existingAttachments.map(\.attachmentId)

            for aIdx in current.localAttachments.indices {
                let staged = current.localAttachments[aIdx]
                if let already = staged.uploadedAttachment {
                    attachmentIds.append(already.attachmentId)
                    continue
                }
                let localURL = store.localAttachmentURL(for: staged)
                let uploaded = try await api.uploadAttachment(
                    fileURL: localURL,
                    filename: staged.filename,
                    mimeType: staged.mimeType,
                    clientRequestId: staged.clientRequestId
                )
                guard self.store === store else { return }
                current.localAttachments[aIdx].uploadedAttachment = uploaded
                attachmentIds.append(uploaded.attachmentId)
                if let liveIdx = queue.firstIndex(where: { $0.id == id }) {
                    queue[liveIdx] = current
                    try? store.savePendingQueue(queue)
                }
            }

            // 2. Create or update memo
            let savedMemo: Memo
            let isCreate = (current.mode == "create")
            if isCreate {
                savedMemo = try await api.createMemo(
                    content: current.content,
                    categoryId: current.categoryId,
                    tags: current.tags,
                    attachmentIds: attachmentIds,
                    relationIds: current.relationIds,
                    isPublic: current.isPublic,
                    source: current.source,
                    clientRequestId: current.clientRequestId
                )
            } else if let targetId = current.targetMemoId {
                savedMemo = try await api.updateMemo(
                    memoId: targetId,
                    content: current.content,
                    categoryId: current.categoryId,
                    tags: current.tags,
                    attachmentIds: attachmentIds,
                    relationIds: current.relationIds,
                    isPublic: current.isPublic,
                    source: current.source,
                    expectedUpdatedAt: current.expectedUpdatedAt
                )
            } else {
                throw AimoError.invalidURL
            }

            guard self.store === store else { return }
            if let liveIdx = queue.firstIndex(where: { $0.id == id }) {
                let finished = queue.remove(at: liveIdx)
                for att in finished.localAttachments {
                    store.removeLocalAttachment(att)
                }
                try? store.savePendingQueue(queue)
            }
            onMemoSynced?(savedMemo, isCreate)
        } catch let error as AimoError {
            guard self.store === store, let liveIdx = queue.firstIndex(where: { $0.id == id }) else { return }
            switch error {
            case .expired:
                queue[liveIdx].state = .queued
                queue[liveIdx].hint = "登录已过期，重新登录后继续同步"
                try? store.savePendingQueue(queue)
                onSessionExpired?()
            case .writeConflict:
                queue[liveIdx].state = .conflict
                queue[liveIdx].hint = "云端笔记已被修改，可另存为私密新笔记或放弃。"
                if let targetId = queue[liveIdx].targetMemoId,
                   let latest = try? await api.getMemo(memoId: targetId) {
                    queue[liveIdx].serverMemo = latest
                }
                try? store.savePendingQueue(queue)
            case .missingResource:
                queue[liveIdx].state = .conflict
                queue[liveIdx].hint = "原笔记在云端已不存在，可另存为私密新笔记。"
                try? store.savePendingQueue(queue)
            case .networkUnreachable:
                queue[liveIdx].state = .queued
                let host = URL(string: api.origin)?.host ?? api.origin
                queue[liveIdx].hint = "无法连接 \(host)，已暂存本地，恢复后自动同步"
                try? store.savePendingQueue(queue)
            case .networkUncertain:
                queue[liveIdx].state = .uncertain
                queue[liveIdx].hint = Self.uncertainHint
                try? store.savePendingQueue(queue)
            case .cancelled:
                queue[liveIdx].state = .queued
                queue[liveIdx].hint = "已暂停，等待下次同步"
                try? store.savePendingQueue(queue)
            default:
                queue[liveIdx].state = .failed
                queue[liveIdx].hint = error.localizedDescription
                lastSyncError = error.localizedDescription
                try? store.savePendingQueue(queue)
            }
        } catch {
            guard self.store === store, let liveIdx = queue.firstIndex(where: { $0.id == id }) else { return }
            let classified = AimoProtocol.classifyTransportError(error)
            if case .networkUnreachable = classified {
                queue[liveIdx].state = .queued
                queue[liveIdx].hint = "离线暂存，联网后自动同步"
            } else {
                queue[liveIdx].state = .uncertain
                queue[liveIdx].hint = Self.uncertainHint
            }
            try? store.savePendingQueue(queue)
        }
    }
}
