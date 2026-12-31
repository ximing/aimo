import Foundation
import XCTest
@testable import AimoMac

private final class MockURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        do {
            let (resp, data) = try handler(request)
            client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@MainActor
final class OfflineSyncTests: XCTestCase {
    private nonisolated(unsafe) var tempDir: URL!

    nonisolated override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("aimo-mac-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    nonisolated override func tearDownWithError() throws {
        MockURLProtocol.handler = nil
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    private func makeSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    func testAccountStoresAreStrictlyIsolated() throws {
        let storeA = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "uid-a")
        let storeB = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "uid-b")

        let draft = MemoDraft(
            key: "create", memoId: nil, content: "A 的私密草稿", categoryId: nil,
            tags: ["私密"], relationIds: [], isPublic: false,
            existingAttachments: [], pendingAttachments: [], expectedUpdatedAt: nil, updatedAt: 100
        )
        try storeA.saveDraft(draft)

        XCTAssertEqual(storeA.loadDraft(key: "create")?.content, "A 的私密草稿")
        XCTAssertNil(storeB.loadDraft(key: "create"))
    }

    func testCreateWithStagedAttachmentSyncsAndCleansUp() async throws {
        let store = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "u1")
        let staged = try store.stageLocalData(Data("hello-img".utf8), filename: "clip.png", mimeType: "image/png")
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.localAttachmentURL(for: staged).path))

        var uploadedCount = 0
        var createdMemoClientId: String?

        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/v1/attachments/upload" {
                uploadedCount += 1
                let json = """
                {"code":0,"data":{"message":"ok","attachment":{"attachmentId":"att-1","filename":"clip.png","url":"https://cdn.test/clip.png","type":"image/png","size":9,"createdAt":1700000000000}}}
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(json.utf8))
            }
            if path == "/api/v1/memos" && req.httpMethod == "POST" {
                if let body = req.httpBody ?? Self.readStream(req.httpBodyStream),
                   let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    createdMemoClientId = obj["clientRequestId"] as? String
                }
                let json = """
                {"code":0,"data":{"message":"ok","memo":{"memoId":"m-1","uid":"u1","content":"带附件的测试","type":"text","isPublic":false,"createdAt":1700000000000,"updatedAt":1700000000000}}}
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(json.utf8))
            }
            throw URLError(.badURL)
        }

        let api = AimoAPI(origin: "https://aimo.plus", token: "jwt-1", transport: makeSession())
        var synced: [Memo] = []
        let engine = OfflineSyncEngine()
        engine.configure(
            store: store,
            apiProvider: { api },
            onMemoSynced: { memo, _ in synced.append(memo) },
            onSessionExpired: {}
        )

        let item = try engine.enqueueCreate(
            content: "带附件的测试", categoryId: nil, tags: [], relationIds: [],
            isPublic: false, existingAttachments: [], localAttachments: [staged]
        )
        await engine.syncQueued()

        XCTAssertEqual(uploadedCount, 1)
        XCTAssertEqual(createdMemoClientId, item.clientRequestId)
        XCTAssertEqual(synced.count, 1)
        XCTAssertTrue(engine.queue.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.localAttachmentURL(for: staged).path))
    }

    func testTimeoutMarksUncertainAndDoesNotAutoRetry() async throws {
        let store = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "u2")
        var attempts = 0
        MockURLProtocol.handler = { _ in
            attempts += 1
            throw URLError(.timedOut)
        }

        let api = AimoAPI(origin: "https://aimo.plus", token: "jwt-2", transport: makeSession())
        let engine = OfflineSyncEngine()
        engine.configure(store: store, apiProvider: { api }, onMemoSynced: { _, _ in }, onSessionExpired: {})

        _ = try engine.enqueueCreate(content: "可能已送达", categoryId: nil, tags: [], relationIds: [], isPublic: false)
        await engine.syncQueued()

        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(engine.queue.first?.state, .uncertain)

        // Calling syncQueued() again must NOT auto-resend uncertain items
        await engine.syncQueued()
        XCTAssertEqual(attempts, 1)
    }

    func testEditConflictTransitionsToConflictAndCanSaveAsNewPrivateMemo() async throws {
        let store = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "u3")
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            if path == "/api/v1/memos/m-orig" && req.httpMethod == "PUT" {
                let resp = HTTPURLResponse(url: req.url!, statusCode: 409, httpVersion: nil, headerFields: nil)!
                return (resp, Data(#"{"code":409,"msg":"conflict"}"#.utf8))
            }
            if path == "/api/v1/memos/m-orig" && req.httpMethod == "GET" {
                let json = """
                {"code":0,"data":{"memoId":"m-orig","uid":"u3","content":"云端更新版","type":"text","isPublic":true,"createdAt":100,"updatedAt":200}}
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(json.utf8))
            }
            if path == "/api/v1/memos" && req.httpMethod == "POST" {
                let json = """
                {"code":0,"data":{"message":"ok","memo":{"memoId":"m-copy","uid":"u3","content":"本地修改版","type":"text","isPublic":false,"createdAt":300,"updatedAt":300}}}
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(json.utf8))
            }
            throw URLError(.badURL)
        }

        let api = AimoAPI(origin: "https://aimo.plus", token: "jwt-3", transport: makeSession())
        var createdCopy: Memo?
        let engine = OfflineSyncEngine()
        engine.configure(
            store: store,
            apiProvider: { api },
            onMemoSynced: { memo, isCreate in if isCreate { createdCopy = memo } },
            onSessionExpired: {}
        )

        let orig = Memo(
            memoId: "m-orig", uid: "u3", content: "旧正文", type: "text",
            isPublic: true, createdAt: 100, updatedAt: 150
        )
        let queued = try engine.enqueueEdit(
            memo: orig, content: "本地修改版", categoryId: nil, tags: [], relationIds: [],
            isPublic: true, existingAttachments: [], localAttachments: []
        )
        await engine.syncQueued()

        XCTAssertEqual(engine.queue.first?.state, .conflict)
        XCTAssertEqual(engine.queue.first?.serverMemo?.content, "云端更新版")

        await engine.saveConflictAsNewPrivateMemo(itemId: queued.id)
        XCTAssertEqual(createdCopy?.memoId, "m-copy")
        XCTAssertEqual(createdCopy?.isPublic, false)
        XCTAssertTrue(engine.queue.isEmpty)
    }

    func testInlinePendingNoteAppearsInMainFeedAndTransitionsOnSync() async throws {
        MockURLProtocol.handler = { req in
            if req.url?.path == "/api/v1/memos" && req.httpMethod == "POST" {
                let json = """
                {"code":0,"data":{"message":"ok","memo":{"memoId":"m-synced-1","uid":"u4","content":"主列表可见的待同步笔记","type":"text","isPublic":false,"createdAt":1700000005000,"updatedAt":1700000005000}}}
                """
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (resp, Data(json.utf8))
            }
            throw URLError(.notConnectedToInternet)
        }

        let app = AppCoordinator(transport: makeSession(), baseStorageDirectory: tempDir, persistPreferences: false)
        app.activateSession(
            StoredSession(origin: "https://aimo.plus", token: "tok4", user: UserInfo(uid: "u4", email: "u4@test", nickname: "U4")),
            persistToKeychain: false
        )

        let pending = try app.syncEngine.enqueueCreate(
            content: "主列表可见的待同步笔记", categoryId: nil, tags: [], relationIds: [], isPublic: false
        )
        app.selectPendingItem(pending.id)

        // Before sync completes, pending note is visible right inside the main feed
        XCTAssertEqual(app.inlinePendingCreates.count, 1)
        XCTAssertEqual(app.selectedPendingItem?.id, pending.id)

        // After sync completes, it seamlessly transitions into a cloud memo and stays selected
        await app.syncEngine.syncQueued()
        XCTAssertTrue(app.inlinePendingCreates.isEmpty)
        XCTAssertNil(app.selectedPendingItem)
        XCTAssertEqual(app.memos.first?.memoId, "m-synced-1")
        XCTAssertEqual(app.selectedMemoId, "m-synced-1")
    }

    func testEditPendingItemInPlaceAndWindowDropFlow() async throws {
        let store = AccountStore(baseDirectory: tempDir, origin: "https://aimo.plus", uid: "u5")
        let att1 = try store.stageLocalData(Data("img-1".utf8), filename: "a.png", mimeType: "image/png")
        let att2 = try store.stageLocalData(Data("img-2".utf8), filename: "b.png", mimeType: "image/png")

        let engine = OfflineSyncEngine()
        engine.configure(store: store, apiProvider: { nil }, onMemoSynced: { _, _ in }, onSessionExpired: {})

        let original = try engine.enqueueCreate(
            content: "初稿内容", categoryId: nil, tags: ["旧标签"], relationIds: [],
            isPublic: false, existingAttachments: [], localAttachments: [att1, att2]
        )

        let edited = try engine.updatePendingItem(
            itemId: original.id,
            content: "修改后的待同步内容",
            categoryId: "cat-9",
            tags: ["新标签"],
            relationIds: [],
            isPublic: true,
            existingAttachments: [],
            localAttachments: [att2]
        )

        XCTAssertEqual(edited.clientRequestId, original.clientRequestId)
        XCTAssertEqual(edited.content, "修改后的待同步内容")
        XCTAssertEqual(edited.tags, ["新标签"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.localAttachmentURL(for: att1).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.localAttachmentURL(for: att2).path))

        // Verify window-level drop opens create editor with dropped files when no editor is active
        let app = AppCoordinator(transport: makeSession(), baseStorageDirectory: tempDir, persistPreferences: false)
        app.activateSession(
            StoredSession(origin: "https://aimo.plus", token: "tok5", user: UserInfo(uid: "u5", email: nil, nickname: "U5")),
            persistToKeychain: false
        )
        let fakeURL = tempDir.appendingPathComponent("drop.png")
        app.handleWindowDrop(fileURLs: [fakeURL], imagePayloads: [])
        XCTAssertEqual(app.editorTarget?.initialDroppedFiles, [fakeURL])
    }

    func testMediaCacheDeduplicatesConcurrentDownloads() async throws {
        var hits = 0
        let lock = NSLock()
        MockURLProtocol.handler = { req in
            guard req.url?.path == "/files/photo.png" else {
                throw URLError(.cancelled)
            }
            lock.lock()
            hits += 1
            lock.unlock()
            Thread.sleep(forTimeInterval: 0.08)
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, Data("fake-image-bytes".utf8))
        }

        let cacheDir = tempDir.appendingPathComponent("media-dedup", isDirectory: true)
        let cache = MediaCache(directory: cacheDir, session: makeSession())
        let api = AimoAPI(origin: "https://aimo.plus", token: "tok", transport: makeSession())
        let att = Attachment(
            attachmentId: "att-dedup-1", filename: "photo.png",
            url: "https://aimo.plus/files/photo.png", type: "image/png", size: 16, createdAt: 100
        )

        async let first = cache.fetchLocalFile(for: att, api: api)
        async let second = cache.fetchLocalFile(for: att, api: api)
        let (u1, u2) = try await (first, second)

        XCTAssertEqual(u1, u2)
        XCTAssertEqual(hits, 1)
    }

    func testTrashAndCategoryLifecycle() async throws {
        var restored = false
        var renamed = false
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path == "/api/v1/categories/c1" && req.httpMethod == "PUT" {
                renamed = true
                return (resp, Data(#"{"code":0,"data":{"category":{"categoryId":"c1","name":"新分类"}}}"#.utf8))
            }
            if path == "/api/v1/trash" && req.httpMethod == "GET" {
                let json = """
                {"code":0,"data":{"list":[{"memoId":"m-del","uid":"u6","content":"误删笔记","type":"text","createdAt":100,"updatedAt":100,"deletedAt":200}],"total":1,"page":1,"pageSize":20,"totalPages":1}}
                """
                return (resp, Data(json.utf8))
            }
            if path == "/api/v1/trash/m-del/restore" && req.httpMethod == "POST" {
                restored = true
                return (resp, Data(#"{"code":0,"data":{"message":"ok"}}"#.utf8))
            }
            if path == "/api/v1/memos" && req.httpMethod == "GET" {
                return (resp, Data(#"{"code":0,"data":{"items":[],"pagination":{"total":0,"page":1,"limit":20,"totalPages":1}}}"#.utf8))
            }
            throw URLError(.badURL)
        }

        let app = AppCoordinator(transport: makeSession(), baseStorageDirectory: tempDir, persistPreferences: false)
        app.activateSession(
            StoredSession(origin: "https://aimo.plus", token: "tok6", user: UserInfo(uid: "u6", email: nil, nickname: "U6")),
            persistToKeychain: false
        )
        let cat = Category(categoryId: "c1", uid: "u6", name: "旧分类", color: nil, createdAt: 1, updatedAt: 1)
        app.categories = [cat]
        await app.renameCategory(cat, to: "新分类")
        XCTAssertTrue(renamed)
        XCTAssertEqual(app.categoryNameById["c1"], "新分类")

        await app.loadTrash(page: 1)
        XCTAssertEqual(app.trashMemos.count, 1)
        await app.restoreFromTrash(app.trashMemos[0])
        XCTAssertTrue(restored)
        XCTAssertTrue(app.trashMemos.isEmpty)
    }

    func testChecklistToggleServiceCaptureMemoryTrimAndASR() async throws {
        var updatedContentReceived: String?
        MockURLProtocol.handler = { req in
            let path = req.url?.path ?? ""
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path == "/api/v1/memos/m-chk" && req.httpMethod == "PUT" {
                if let body = req.httpBody ?? Self.readStream(req.httpBodyStream),
                   let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
                    updatedContentReceived = obj["content"] as? String
                }
                let content = updatedContentReceived ?? ""
                let escaped = content.replacingOccurrences(of: "\n", with: "\\n")
                let json = """
                {"code":0,"data":{"memo":{"memoId":"m-chk","uid":"u7","content":"\(escaped)","type":"text","isPublic":false,"createdAt":100,"updatedAt":200}}}
                """
                return (resp, Data(json.utf8))
            }
            if path == "/api/v1/asr/transcribe-and-wait" && req.httpMethod == "POST" {
                let json = """
                {"code":0,"data":{"status":"SUCCEEDED","requestId":"req-1","results":[{"file_url":"https://aimo.plus/a.m4a","transcripts":[{"text":"你好世界，这是语音转写测试。"}]}]}}
                """
                return (resp, Data(json.utf8))
            }
            throw URLError(.cancelled)
        }

        let app = AppCoordinator(transport: makeSession(), baseStorageDirectory: tempDir, persistPreferences: false)
        app.activateSession(
            StoredSession(origin: "https://aimo.plus", token: "tok7", user: UserInfo(uid: "u7", email: nil, nickname: "U7")),
            persistToKeychain: false
        )

        // 1. Checklist toggle via optimistic update + PUT
        let m = Memo(
            memoId: "m-chk", uid: "u7", content: "- [ ] 买牛奶\n- [ ] 写测试", type: "text",
            isPublic: false, createdAt: 100, updatedAt: 150
        )
        app.memos = [m]
        app.selectedMemoId = m.memoId
        app.selectedMemoDetail = m
        await app.toggleChecklist(in: m, index: 0)
        XCTAssertTrue(updatedContentReceived?.contains("- [x] 买牛奶") == true)
        XCTAssertEqual(app.memos.first?.updatedAt, 200)

        // 2. Cloud ASR transcription DTO parsing
        let text = try await app.currentAPI!.transcribeAudio(fileURLs: ["https://aimo.plus/a.m4a"])
        XCTAssertEqual(text, "你好世界，这是语音转写测试。")

        // 3. macOS System Service capture opens create editor with initialText
        app.handleSystemServiceCapture(text: "从 Safari 右键发送来的摘录", fileURLs: [], imagePayloads: [])
        XCTAssertEqual(app.editorTarget?.initialText, "从 Safari 右键发送来的摘录")

        // 4. Memory trim when main window closes clamps >20 memos back to 20 and clears backlinks/trash
        app.editorTarget = nil
        app.memos = (1...35).map { i in
            Memo(memoId: "m-\(i)", uid: "u7", content: "note \(i)", type: "text", createdAt: Int64(i), updatedAt: Int64(i))
        }
        app.backlinks = [m]
        app.trashMemos = [m]
        app.trimMemoryForClosedMainWindow()
        XCTAssertEqual(app.memos.count, 20)
        XCTAssertTrue(app.backlinks.isEmpty)
        XCTAssertTrue(app.trashMemos.isEmpty)

        // 5. Editing a memo that already has a queued edit opens `.editPending` instead of overwriting
        let pendingEdit = try app.syncEngine.enqueueEdit(
            memo: m, content: "第一次离线编辑", categoryId: nil, tags: [], relationIds: [],
            isPublic: false, existingAttachments: [], localAttachments: []
        )
        app.openEditorForMemo(m)
        if case .editPending(let targetPending) = app.editorTarget?.mode {
            XCTAssertEqual(targetPending.id, pendingEdit.id)
        } else {
            XCTFail("Expected openEditorForMemo to open existing pendingEdit")
        }
    }

    private static func readStream(_ stream: InputStream?) -> Data? {
        guard let stream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count > 0 { data.append(buffer, count: count) } else { break }
        }
        return data
    }
}
