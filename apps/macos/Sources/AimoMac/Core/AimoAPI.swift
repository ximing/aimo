import Foundation

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct AimoAPI: Sendable {
    static let defaultSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.urlCredentialStorage = nil
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg, delegate: NoRedirectDelegate(), delegateQueue: nil)
    }()

    let origin: String
    let token: String
    let transport: URLSession

    init(origin: String, token: String, transport: URLSession = Self.defaultSession) {
        self.origin = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        self.token = token
        self.transport = transport
    }

    // MARK: - Core HTTP Helpers

    private func buildURL(path: String, query: [URLQueryItem] = []) throws -> URL {
        guard path.hasPrefix("/api/"),
              var components = URLComponents(string: origin + path)
        else {
            throw AimoError.invalidURL
        }
        if !query.isEmpty {
            components.queryItems = query
        }
        guard let url = components.url else {
            throw AimoError.invalidURL
        }
        return url
    }

    private func performRaw(
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        jsonBody: [String: Any]? = nil,
        timeout: TimeInterval = 30
    ) async throws -> (Data, Int) {
        let url = try buildURL(path: path, query: query)
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let jsonBody {
            req.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        do {
            let (data, response) = try await transport.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw AimoError.invalidResponse(0)
            }
            return (data, http.statusCode)
        } catch {
            throw AimoProtocol.classifyTransportError(error)
        }
    }

    private func request<T: Decodable>(
        _ type: T.Type,
        method: String = "GET",
        path: String,
        query: [URLQueryItem] = [],
        jsonBody: [String: Any]? = nil,
        timeout: TimeInterval = 30
    ) async throws -> T {
        let (data, status) = try await performRaw(
            method: method, path: path, query: query, jsonBody: jsonBody, timeout: timeout
        )
        return try AimoProtocol.decodeEnvelope(type, status: status, data: data)
    }

    private func requestPlain<T: Decodable>(
        _ type: T.Type,
        method: String = "GET",
        path: String,
        timeout: TimeInterval = 20
    ) async throws -> T {
        let (data, status) = try await performRaw(method: method, path: path, timeout: timeout)
        if status == 401 { throw AimoError.expired }
        guard (200...299).contains(status) else { throw AimoError.invalidResponse(status) }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw AimoError.invalidResponse(status)
        }
    }

    // MARK: - Auth & User

    func oidcStatus() async throws -> OidcStatus {
        try await requestPlain(OidcStatus.self, path: "/api/v1/auth/oidc/status")
    }

    func oidcAccount() async throws -> OidcAccount {
        try await requestPlain(OidcAccount.self, path: "/api/v1/auth/oidc/account")
    }

    func exchangeOidcMobile(code: String, verifier: String) async throws -> LoginResponse {
        try await request(
            LoginResponse.self,
            method: "POST",
            path: "/api/v1/auth/oidc/mobile-exchange",
            jsonBody: ["code": code, "verifier": verifier]
        )
    }

    func login(email: String, password: String) async throws -> LoginResponse {
        try await request(
            LoginResponse.self,
            method: "POST",
            path: "/api/v1/auth/login",
            jsonBody: ["email": email, "password": password]
        )
    }

    func register(email: String, password: String, nickname: String?) async throws -> UserInfo {
        struct Wrap: Decodable { let user: UserInfo }
        var body: [String: Any] = ["email": email, "password": password]
        if let nickname, !nickname.isEmpty { body["nickname"] = nickname }
        return try await request(Wrap.self, method: "POST", path: "/api/v1/auth/register", jsonBody: body).user
    }

    func logout() async {
        _ = try? await performRaw(method: "POST", path: "/api/v1/auth/logout", timeout: 8)
    }

    func getUserInfo() async throws -> UserInfo {
        try await request(UserInfo.self, path: "/api/v1/user/info")
    }

    func updateNickname(_ nickname: String) async throws -> UserInfo {
        struct Wrap: Decodable { let user: UserInfo }
        return try await request(
            Wrap.self,
            method: "PUT",
            path: "/api/v1/user/info",
            jsonBody: ["nickname": nickname]
        ).user
    }

    // MARK: - Memos

    func listMemos(filter: MemoFilter, page: Int = 1, limit: Int = 20) async throws -> PaginatedMemos {
        let trimmedSearch = filter.search.trimmingCharacters(in: .whitespacesAndNewlines)
        if filter.semanticSearch && !trimmedSearch.isEmpty {
            var body: [String: Any] = [
                "query": trimmedSearch,
                "page": page,
                "limit": limit,
            ]
            if let cat = filter.categoryId { body["categoryId"] = cat }
            if let start = filter.startDate { body["startDate"] = Int64(start.timeIntervalSince1970 * 1000) }
            if let end = filter.endDate { body["endDate"] = Int64(end.timeIntervalSince1970 * 1000) }
            return try await request(
                PaginatedMemos.self,
                method: "POST",
                path: "/api/v1/memos/search/vector",
                jsonBody: body,
                timeout: 45
            )
        }

        var query: [URLQueryItem] = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "sortBy", value: filter.sortBy.rawValue),
            URLQueryItem(name: "sortOrder", value: filter.sortOrder.rawValue),
        ]
        if !trimmedSearch.isEmpty {
            query.append(URLQueryItem(name: "search", value: trimmedSearch))
        }
        if let cat = filter.categoryId {
            query.append(URLQueryItem(name: "categoryId", value: cat))
        }
        for tag in filter.tagNames {
            query.append(URLQueryItem(name: "tags[]", value: tag))
        }
        if let start = filter.startDate {
            query.append(URLQueryItem(name: "startDate", value: String(Int64(start.timeIntervalSince1970 * 1000))))
        }
        if let end = filter.endDate {
            query.append(URLQueryItem(name: "endDate", value: String(Int64(end.timeIntervalSince1970 * 1000))))
        }
        return try await request(PaginatedMemos.self, path: "/api/v1/memos", query: query)
    }

    func getMemo(memoId: String) async throws -> Memo {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        return try await request(Memo.self, path: "/api/v1/memos/\(memoId)")
    }

    func createMemo(
        content: String,
        categoryId: String?,
        tags: [String],
        attachmentIds: [String],
        relationIds: [String],
        isPublic: Bool,
        source: String? = nil,
        clientRequestId: String?
    ) async throws -> Memo {
        struct Wrap: Decodable { let memo: Memo }
        var body: [String: Any] = [
            "content": content,
            "type": "text",
            "isPublic": isPublic,
        ]
        if let clientRequestId, AimoProtocol.validClientRequestId(clientRequestId) {
            body["clientRequestId"] = clientRequestId
        }
        if let categoryId, !categoryId.isEmpty, categoryId != MemoFilter.uncategorizedSentinel {
            body["categoryId"] = categoryId
        }
        if let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            body["source"] = source
        }
        if !tags.isEmpty { body["tags"] = tags }
        if !attachmentIds.isEmpty { body["attachments"] = attachmentIds }
        if !relationIds.isEmpty { body["relationIds"] = relationIds }
        return try await request(Wrap.self, method: "POST", path: "/api/v1/memos", jsonBody: body).memo
    }

    func updateMemo(
        memoId: String,
        content: String,
        categoryId: String?,
        tags: [String],
        attachmentIds: [String],
        relationIds: [String],
        isPublic: Bool,
        source: String? = nil,
        expectedUpdatedAt: Int64?
    ) async throws -> Memo {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        struct Wrap: Decodable { let memo: Memo }
        var body: [String: Any] = [
            "content": content,
            "tags": tags,
            "attachments": attachmentIds,
            "relationIds": relationIds,
            "isPublic": isPublic,
        ]
        if let expectedUpdatedAt {
            body["expectedUpdatedAt"] = expectedUpdatedAt
        }
        if let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            body["source"] = source
        } else if source != nil {
            body["source"] = ""
        }
        if let categoryId, !categoryId.isEmpty, categoryId != MemoFilter.uncategorizedSentinel {
            body["categoryId"] = categoryId
        } else {
            body["categoryId"] = NSNull()
        }
        return try await request(Wrap.self, method: "PUT", path: "/api/v1/memos/\(memoId)", jsonBody: body).memo
    }

    func deleteMemo(memoId: String) async throws {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        struct Empty: Decodable {}
        _ = try await request(Empty.self, method: "DELETE", path: "/api/v1/memos/\(memoId)")
    }

    func pollNewMemos(latestMemoId: String, sortBy: MemoSortField) async throws -> PollMemosResponse {
        try await request(
            PollMemosResponse.self,
            path: "/api/v1/memos/poll",
            query: [
                URLQueryItem(name: "latestMemoId", value: latestMemoId),
                URLQueryItem(name: "sortBy", value: sortBy.rawValue),
            ]
        )
    }

    func getBacklinks(memoId: String, limit: Int = 20) async throws -> [Memo] {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        return try await request(
            PaginatedMemos.self,
            path: "/api/v1/memos/\(memoId)/backlinks",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        ).items
    }

    func getRelatedMemos(memoId: String, limit: Int = 8) async throws -> [Memo] {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        return try await request(
            PaginatedMemos.self,
            path: "/api/v1/memos/\(memoId)/related",
            query: [URLQueryItem(name: "limit", value: String(limit))]
        ).items
    }

    // MARK: - Categories & Tags

    func getCategories() async throws -> [Category] {
        struct Wrap: Decodable { let categories: [Category] }
        return try await request(Wrap.self, path: "/api/v1/categories").categories
    }

    func createCategory(name: String, color: String? = nil) async throws -> Category {
        struct Wrap: Decodable { let category: Category }
        var body: [String: Any] = ["name": name]
        if let color { body["color"] = color }
        return try await request(Wrap.self, method: "POST", path: "/api/v1/categories", jsonBody: body).category
    }

    func updateCategory(categoryId: String, name: String, color: String? = nil) async throws -> Category {
        struct Wrap: Decodable { let category: Category }
        var body: [String: Any] = ["name": name]
        if let color { body["color"] = color }
        return try await request(Wrap.self, method: "PUT", path: "/api/v1/categories/\(categoryId)", jsonBody: body).category
    }

    func deleteCategory(categoryId: String) async throws {
        struct Empty: Decodable {}
        _ = try await request(Empty.self, method: "DELETE", path: "/api/v1/categories/\(categoryId)")
    }

    // MARK: - Trash

    func listTrash(page: Int = 1, pageSize: Int = 20, keyword: String? = nil) async throws -> TrashListResponse {
        var query = [
            URLQueryItem(name: "page", value: String(page)),
            URLQueryItem(name: "pageSize", value: String(pageSize)),
            URLQueryItem(name: "sortBy", value: "deletedAt_desc"),
        ]
        if let kw = keyword?.trimmingCharacters(in: .whitespacesAndNewlines), !kw.isEmpty {
            query.append(URLQueryItem(name: "keyword", value: kw))
        }
        return try await request(TrashListResponse.self, path: "/api/v1/trash", query: query)
    }

    func restoreMemo(memoId: String) async throws {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        struct Empty: Decodable {}
        _ = try await request(Empty.self, method: "POST", path: "/api/v1/trash/\(memoId)/restore")
    }

    func permanentlyDeleteMemo(memoId: String) async throws {
        guard AimoProtocol.validMemoId(memoId) else { throw AimoError.invalidURL }
        struct Empty: Decodable {}
        _ = try await request(Empty.self, method: "DELETE", path: "/api/v1/trash/\(memoId)")
    }

    func getTags() async throws -> [Tag] {
        struct Wrap: Decodable { let tags: [Tag] }
        return try await request(Wrap.self, path: "/api/v1/tags").tags
    }

    // MARK: - Insights

    func getActivityStats(days: Int = 84) async throws -> ActivityStats {
        try await request(
            ActivityStats.self,
            path: "/api/v1/insights/activity",
            query: [URLQueryItem(name: "days", value: String(days))]
        )
    }

    func getOnThisDay() async throws -> OnThisDayResponse {
        try await request(OnThisDayResponse.self, path: "/api/v1/insights/on-this-day")
    }

    func getDailyRecommendations() async throws -> DailyRecommendationsResponse {
        try await request(DailyRecommendationsResponse.self, path: "/api/v1/insights/daily-recommendations")
    }

    // MARK: - Attachments & OCR

    /// Streams a file from disk into a temporary multipart payload off the main thread
    /// to avoid double-copying large videos/files in RAM.
    func uploadAttachment(
        fileURL: URL,
        filename: String,
        mimeType: String,
        clientRequestId: String? = nil
    ) async throws -> Attachment {
        struct Wrap: Decodable { let attachment: Attachment }
        let url = try buildURL(path: "/api/v1/attachments/upload")
        let boundary = "AimoMacBoundary-\(UUID().uuidString)"
        let safeFilename = filename.replacingOccurrences(of: "\"", with: "_")

        let tempFileURL: URL = try await Task.detached(priority: .userInitiated) {
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("aimo-upload-\(UUID().uuidString).multipart")
            guard FileManager.default.createFile(atPath: tmp.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw AimoError.storage("无法准备上传临时文件。")
            }
            let out = try FileHandle(forWritingTo: tmp)
            defer { try? out.close() }

            if let clientRequestId, AimoProtocol.validClientRequestId(clientRequestId) {
                var field = "--\(boundary)\r\n"
                field += "Content-Disposition: form-data; name=\"clientRequestId\"\r\n\r\n"
                field += "\(clientRequestId)\r\n"
                try out.write(contentsOf: Data(field.utf8))
            }
            var header = "--\(boundary)\r\n"
            header += "Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFilename)\"\r\n"
            header += "Content-Type: \(mimeType)\r\n\r\n"
            try out.write(contentsOf: Data(header.utf8))

            let input = try FileHandle(forReadingFrom: fileURL)
            defer { try? input.close() }
            while let chunk = try input.read(upToCount: 512 * 1024), !chunk.isEmpty {
                try out.write(contentsOf: chunk)
            }
            try out.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
            return tmp
        }.value

        defer { try? FileManager.default.removeItem(at: tempFileURL) }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 180)
        req.httpMethod = "POST"
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        do {
            let (respData, response) = try await transport.upload(for: req, fromFile: tempFileURL)
            guard let http = response as? HTTPURLResponse else {
                throw AimoError.invalidResponse(0)
            }
            return try AimoProtocol.decodeEnvelope(Wrap.self, status: http.statusCode, data: respData).attachment
        } catch {
            throw AimoProtocol.classifyTransportError(error)
        }
    }

    func uploadAttachment(
        data: Data,
        filename: String,
        mimeType: String,
        clientRequestId: String? = nil
    ) async throws -> Attachment {
        struct Wrap: Decodable { let attachment: Attachment }
        let url = try buildURL(path: "/api/v1/attachments/upload")
        let boundary = "AimoMacBoundary-\(UUID().uuidString)"
        var body = Data()

        func appendField(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\n".utf8))
            body.append(Data("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".utf8))
            body.append(Data("\(value)\r\n".utf8))
        }

        if let clientRequestId, AimoProtocol.validClientRequestId(clientRequestId) {
            appendField("clientRequestId", clientRequestId)
        }

        let safeFilename = filename.replacingOccurrences(of: "\"", with: "_")
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(safeFilename)\"\r\n".utf8))
        body.append(Data("Content-Type: \(mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        req.httpMethod = "POST"
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = body

        do {
            let (respData, response) = try await transport.data(for: req)
            guard let http = response as? HTTPURLResponse else {
                throw AimoError.invalidResponse(0)
            }
            return try AimoProtocol.decodeEnvelope(Wrap.self, status: http.statusCode, data: respData).attachment
        } catch {
            throw AimoProtocol.classifyTransportError(error)
        }
    }

    func getAttachment(attachmentId: String) async throws -> Attachment {
        try await request(Attachment.self, path: "/api/v1/attachments/\(attachmentId)")
    }

    func downloadAttachment(attachmentId: String) async throws -> Data {
        let (data, status) = try await performRaw(
            method: "GET",
            path: "/api/v1/attachments/\(attachmentId)/download",
            timeout: 120
        )
        if status == 401 { throw AimoError.expired }
        guard (200...299).contains(status) else { throw AimoError.invalidResponse(status) }
        return data
    }

    func parseCloudOCR(base64DataURLs: [String]) async throws -> [String] {
        try await request(
            OcrParseResponse.self,
            method: "POST",
            path: "/api/v1/ocr/parse",
            jsonBody: ["files": base64DataURLs],
            timeout: 90
        ).texts
    }

    func transcribeAudio(fileURLs: [String], languageHints: [String] = ["zh", "en"]) async throws -> String {
        let res = try await request(
            ASRResultResponse.self,
            method: "POST",
            path: "/api/v1/asr/transcribe-and-wait",
            jsonBody: [
                "fileUrls": fileURLs,
                "languageHints": languageHints,
            ],
            timeout: 180
        )
        let texts = (res.results ?? []).flatMap { file in
            (file.transcripts ?? []).map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
        }.filter { !$0.isEmpty }
        return texts.joined(separator: "\n")
    }

    // MARK: - AI Tools

    func generateTags(content: String, memoId: String? = nil) async throws -> [String] {
        var body: [String: Any] = ["content": content]
        if let memoId { body["memoId"] = memoId }
        return try await request(
            GenerateTagsResponse.self,
            method: "POST",
            path: "/api/v1/ai/generate-tags",
            jsonBody: body,
            timeout: 45
        ).tags
    }

    func composeMemos(sources: [Memo], brief: String) async throws -> String {
        let sourceObjects: [[String: Any]] = sources.map {
            ["memoId": $0.memoId, "updatedAt": $0.updatedAt]
        }
        return try await request(
            ComposeMemosResponse.self,
            method: "POST",
            path: "/api/v1/ai/compose",
            jsonBody: ["sources": sourceObjects, "brief": brief],
            timeout: 90
        ).draft
    }

    // MARK: - Spaced Repetition

    func getSRSettings() async throws -> SRSettings {
        try await request(SRSettings.self, path: "/api/v1/spaced-repetition/settings")
    }

    func updateSRSettings(enabled: Bool? = nil, dailyLimit: Int? = nil) async throws -> SRSettings {
        var body: [String: Any] = [:]
        if let enabled { body["srEnabled"] = enabled }
        if let dailyLimit { body["srDailyLimit"] = dailyLimit }
        return try await request(
            SRSettings.self,
            method: "PUT",
            path: "/api/v1/spaced-repetition/settings",
            jsonBody: body
        )
    }

    func getDueCards() async throws -> SRDueResponse {
        try await request(SRDueResponse.self, path: "/api/v1/spaced-repetition/due")
    }

    func getSRStats() async throws -> SRStatsResponse {
        try await request(SRStatsResponse.self, path: "/api/v1/spaced-repetition/stats")
    }

    func reviewCard(
        cardId: String,
        quality: SRReviewQuality,
        expectedNextReviewAt: String?
    ) async throws -> SRCard {
        struct Wrap: Decodable { let card: SRCard }
        var body: [String: Any] = ["quality": quality.rawValue]
        if let expectedNextReviewAt { body["expectedNextReviewAt"] = expectedNextReviewAt }
        return try await request(
            Wrap.self,
            method: "POST",
            path: "/api/v1/spaced-repetition/cards/\(cardId)/review",
            jsonBody: body
        ).card
    }

    func importExistingMemosToSR() async throws -> (imported: Int, skipped: Int) {
        struct Wrap: Decodable { let imported: Int; let skipped: Int }
        let res = try await request(
            Wrap.self,
            method: "POST",
            path: "/api/v1/spaced-repetition/import-existing",
            timeout: 60
        )
        return (res.imported, res.skipped)
    }
}
