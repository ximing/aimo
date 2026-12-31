import Foundation

struct ReleaseUpdateInfo: Equatable, Sendable {
    let currentVersion: String
    let latestVersion: String
    let hasUpdate: Bool
    let downloadURL: URL
    let releaseNotes: String?
}

/// User-initiated GitHub Releases update checker (never auto-pings on launch).
/// Supports both semver tags (`v1.2.3`) and rolling tags (`desktop` with title `AIMO Desktop 0.9.14`).
enum UpdateChecker {
    static let repoSlug = "ximing/aimo"

    static var currentAppVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.9.14"
    }

    private struct GitHubAsset: Decodable {
        let name: String
        let browser_download_url: String
    }

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let name: String?
        let html_url: String
        let body: String?
        let assets: [GitHubAsset]?
    }

    static func checkForUpdates(
        currentVersion: String = currentAppVersion,
        transport: URLSession = AimoAPI.defaultSession
    ) async throws -> ReleaseUpdateInfo {
        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest") else {
            throw AimoError.invalidURL
        }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("AIMO-Native-macOS/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await transport.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AimoError.invalidResponse(0)
        }
        guard (200...299).contains(http.statusCode) else {
            throw AimoError.server(code: http.statusCode, message: "暂时无法获取 GitHub 发版信息（HTTP \(http.statusCode)）。")
        }
        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let assets = release.assets ?? []
        let latest = extractVersion(
            tagName: release.tag_name,
            releaseName: release.name,
            assetNames: assets.map(\.name)
        ) ?? normalizeVersion(release.tag_name)
        let current = normalizeVersion(currentVersion)
        let newer = isVersion(latest, newerThan: current)

        // Match CI's `AIMO-Native-<version>-macos-aarch64.dmg` / `x86_64.dmg` (plus `arm64` alias)
        #if arch(arm64)
        let archHints = ["aarch64", "arm64"]
        #else
        let archHints = ["x86_64", "x64"]
        #endif

        let preferredAsset = assets.first { asset in
            asset.name.hasPrefix("AIMO-Native-")
                && asset.name.hasSuffix(".dmg")
                && archHints.contains(where: { asset.name.lowercased().contains($0) })
        } ?? assets.first {
            $0.name.hasPrefix("AIMO-Native-") && $0.name.hasSuffix(".dmg")
        }

        let targetURL = preferredAsset.flatMap { URL(string: $0.browser_download_url) }
            ?? URL(string: release.html_url)
            ?? URL(string: "https://github.com/\(repoSlug)/releases")!

        return ReleaseUpdateInfo(
            currentVersion: current,
            latestVersion: latest,
            hasUpdate: newer,
            downloadURL: targetURL,
            releaseNotes: release.body
        )
    }

    /// Extracts a `major.minor.patch` version from native DMG assets, release title, or tag name.
    static func extractVersion(tagName: String, releaseName: String?, assetNames: [String]) -> String? {
        for name in assetNames where name.hasPrefix("AIMO-Native-") {
            if let v = firstSemver(in: name) { return v }
        }
        if let releaseName, let v = firstSemver(in: releaseName) {
            return v
        }
        if let v = firstSemver(in: tagName) {
            return v
        }
        for name in assetNames {
            if let v = firstSemver(in: name) { return v }
        }
        return nil
    }

    private static let semverRegex = try? NSRegularExpression(pattern: #"(\d+\.\d+(?:\.\d+)?)"#)

    private static func firstSemver(in text: String) -> String? {
        guard let regex = semverRegex else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text)
        else { return nil }
        return String(text[range])
    }

    static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") {
            s.removeFirst()
        }
        return s
    }

    static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        let a = parseSemverParts(candidate)
        let b = parseSemverParts(current)
        guard !a.isEmpty else { return false }
        let count = max(a.count, b.count)
        for i in 0..<count {
            let av = i < a.count ? a[i] : 0
            let bv = i < b.count ? b[i] : 0
            if av != bv { return av > bv }
        }
        return false
    }

    private static func parseSemverParts(_ version: String) -> [Int] {
        let core = version.split(separator: "-", maxSplits: 1).first.map(String.init) ?? version
        let parts = core.split(separator: ".").compactMap { Int($0) }
        return parts
    }
}
