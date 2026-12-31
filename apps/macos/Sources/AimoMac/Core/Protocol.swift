import Foundation

enum AimoError: Error, LocalizedError, Equatable {
    case expired
    case missingResource(String)
    case writeConflict
    case networkUnreachable(String)
    case networkUncertain(String)
    case invalidOrigin
    case invalidURL
    case invalidResponse(Int)
    case server(code: Int, message: String)
    case keychain(OSStatus)
    case storage(String)
    case cancelled

    var errorDescription: String? {
        switch self {
        case .expired:
            "登录已失效，请重新登录。"
        case .missingResource(let msg):
            msg.isEmpty ? "资源不存在或已被删除。" : msg
        case .writeConflict:
            "云端笔记已变化，请核对后再保存或另存为私密新笔记。"
        case .networkUnreachable(let msg):
            msg.isEmpty ? "当前无法连接服务器，请检查网络。" : msg
        case .networkUncertain(let msg):
            msg.isEmpty ? "请求可能已送达，请先核对云端。不会自动重发。" : msg
        case .invalidOrigin:
            "服务地址无效，仅支持 HTTPS 或本机调试地址。"
        case .invalidURL:
            "无效的请求地址。"
        case .invalidResponse(let status):
            "服务返回异常（HTTP \(status)），请稍后再试。"
        case .server(_, let message):
            message.isEmpty ? "请求失败，请稍后重试。" : message
        case .keychain(let status):
            "无法访问系统钥匙串（\(status)），请解锁后重试。"
        case .storage(let message):
            message
        case .cancelled:
            "已取消操作。"
        }
    }
}

struct AimoEnvelope<T: Decodable>: Decodable {
    let code: Int
    let data: T?
    let msg: String?
    let message: String?
}

enum AimoProtocol {
    static let defaultOrigin = "https://aimo.plus"
    static let sessionErrorCodes: Set<Int> = [4, 1003, 1004, 1005]

    static func normalizedOrigin(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil
        else {
            throw AimoError.invalidOrigin
        }
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "[::1]"
        guard scheme == "https" || (scheme == "http" && isLocal) else {
            throw AimoError.invalidOrigin
        }
        var clean = "\(scheme)://\(host)"
        if let port = components.port {
            clean += ":\(port)"
        }
        return clean
    }

    static func decodeEnvelope<T: Decodable>(_ type: T.Type, status: Int, data: Data) throws -> T {
        if status == 401 {
            throw AimoError.expired
        }
        let decoder = JSONDecoder()
        let envelope: AimoEnvelope<T>
        do {
            envelope = try decoder.decode(AimoEnvelope<T>.self, from: data)
        } catch {
            if status == 409 {
                throw AimoError.writeConflict
            }
            throw AimoError.invalidResponse(status)
        }
        if sessionErrorCodes.contains(envelope.code) {
            throw AimoError.expired
        }
        if status == 409 && envelope.code == 409 {
            throw AimoError.writeConflict
        }
        if envelope.code == 3 && (status == 200 || status == 404) {
            throw AimoError.missingResource(envelope.msg ?? envelope.message ?? "资源不存在")
        }
        guard envelope.code == 0, (200...299).contains(status) else {
            throw AimoError.server(
                code: envelope.code,
                message: envelope.msg ?? envelope.message ?? "请求失败（HTTP \(status)）"
            )
        }
        guard let payload = envelope.data else {
            throw AimoError.invalidResponse(status)
        }
        return payload
    }

    static func validMemoId(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_-]{1,191}\z"#, options: .regularExpression) != nil
    }

    static func validClientRequestId(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9._:-]{16,64}\z"#, options: .regularExpression) != nil
    }

    /// Strictly parses `aimomac://auth/callback?code=<8 digits>`.
    static func extractOidcCode(from url: URL?) -> String? {
        guard let url,
              url.scheme == "aimomac",
              url.host == "auth",
              url.path == "/callback",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.percentEncodedPath == "/callback",
              parts.user == nil,
              parts.password == nil,
              parts.port == nil,
              parts.fragment == nil,
              parts.queryItems?.count == 1,
              let item = parts.queryItems?.first,
              item.name == "code",
              let code = item.value,
              code.range(of: #"^[0-9]{8}\z"#, options: .regularExpression) != nil
        else {
            return nil
        }
        return code
    }

    static func shareURL(for memoId: String, origin: String) -> String {
        let base = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        let encoded = memoId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? memoId
        return "\(base)/share/\(encoded)"
    }

    static func resolveMediaURL(_ path: String, origin: String) -> URL? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.lowercased().hasPrefix("https://") || trimmed.lowercased().hasPrefix("http://") {
            return URL(string: trimmed)
        }
        if trimmed.hasPrefix("//") || trimmed.contains(":") {
            return nil
        }
        let base = origin.hasSuffix("/") ? String(origin.dropLast()) : origin
        let suffix = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        return URL(string: base + suffix)
    }

    /// Distinguishes definitely-not-sent network errors from uncertain timeouts / drops.
    static func classifyTransportError(_ error: Error) -> AimoError {
        if let aimo = error as? AimoError { return aimo }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorCancelled:
                return .cancelled
            case NSURLErrorNotConnectedToInternet,
                 NSURLErrorCannotFindHost,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorDNSLookupFailed,
                 NSURLErrorInternationalRoamingOff,
                 NSURLErrorDataNotAllowed:
                return .networkUnreachable("当前处于离线状态，已暂存到本地队列。")
            default:
                return .networkUncertain("请求可能已送达，请先核对云端。不会自动重发。")
            }
        }
        return .networkUncertain(error.localizedDescription)
    }
}
