import AppKit
import AuthenticationServices
import CryptoKit
import Foundation
import Security

enum KeychainStore {
    private static let service = "plus.aimo.notes.mac"
    private static let account = "session-v1"

    private static var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func readSession() throws -> StoredSession? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw AimoError.keychain(status)
        }
        return try? JSONDecoder().decode(StoredSession.self, from: data)
    }

    static func saveSession(_ session: StoredSession?) throws {
        guard let session else {
            let status = SecItemDelete(baseQuery as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw AimoError.keychain(status)
            }
            return
        }
        let encoded = try JSONEncoder().encode(session)
        let updateFields = [kSecValueData as String: encoded]
        var status = SecItemUpdate(baseQuery as CFDictionary, updateFields as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = encoded
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw AimoError.keychain(status)
        }
    }
}

enum PKCEHelper {
    static func randomHex(byteCount: Int = 32) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            for i in 0..<byteCount { bytes[i] = UInt8.random(in: 0...255) }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func sha256Hex(_ input: String) -> String {
        let digest = SHA256.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

@MainActor
final class OIDCAuthenticator: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var activeSession: ASWebAuthenticationSession?
    private(set) var lastVerifier: String?
    private(set) var lastOrigin: String?
    weak var anchorWindow: NSWindow?

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchorWindow ?? NSApp.keyWindow ?? NSApp.windows.first ?? NSWindow()
    }

    func signIn(origin: String, transport: URLSession = AimoAPI.defaultSession) async throws -> LoginResponse {
        let cleanOrigin = try AimoProtocol.normalizedOrigin(origin)
        let verifier = PKCEHelper.randomHex(byteCount: 32)
        let challenge = PKCEHelper.sha256Hex(verifier)
        self.lastVerifier = verifier
        self.lastOrigin = cleanOrigin

        var components = URLComponents(string: "\(cleanOrigin)/api/v1/auth/oidc/start")
        components?.queryItems = [
            URLQueryItem(name: "client", value: "macos"),
            URLQueryItem(name: "challenge", value: challenge),
        ]
        guard let startURL = components?.url else {
            throw AimoError.invalidURL
        }

        let callbackURL: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: startURL,
                callbackURLScheme: "aimomac"
            ) { [weak self] url, error in
                Task { @MainActor in
                    self?.activeSession = nil
                    if let error = error as? ASWebAuthenticationSessionError,
                       error.code == .canceledLogin {
                        continuation.resume(throwing: AimoError.cancelled)
                        return
                    }
                    if let error {
                        continuation.resume(throwing: AimoError.networkUncertain(error.localizedDescription))
                        return
                    }
                    guard let url else {
                        continuation.resume(throwing: AimoError.invalidResponse(0))
                        return
                    }
                    continuation.resume(returning: url)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = true
            self.activeSession = session
            if !session.start() {
                self.activeSession = nil
                continuation.resume(throwing: AimoError.networkUncertain("无法打开系统认证窗口。"))
            }
        }

        guard let code = AimoProtocol.extractOidcCode(from: callbackURL) else {
            throw AimoError.server(code: 401, message: "统一登录未能完成，请重试。")
        }

        let api = AimoAPI(origin: cleanOrigin, token: "", transport: transport)
        let response = try await api.exchangeOidcMobile(code: code, verifier: verifier)
        self.lastVerifier = nil
        return response
    }

    /// Fallback manual exchange if the user copied the 8-digit PIN from the browser page.
    func redeemManualCode(_ rawCode: String, transport: URLSession = AimoAPI.defaultSession) async throws -> LoginResponse {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        guard code.range(of: #"^[0-9]{8}\z"#, options: .regularExpression) != nil else {
            throw AimoError.server(code: 400, message: "请输入 8 位数字登录码。")
        }
        guard let verifier = lastVerifier, let origin = lastOrigin else {
            throw AimoError.server(code: 401, message: "请先点击「使用统一账号登录」发起本次登录。")
        }
        let api = AimoAPI(origin: origin, token: "", transport: transport)
        let response = try await api.exchangeOidcMobile(code: code, verifier: verifier)
        self.lastVerifier = nil
        return response
    }

    func cancel() {
        activeSession?.cancel()
        activeSession = nil
    }
}
