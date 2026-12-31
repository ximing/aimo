import AppKit
import Foundation
import ImageIO

/// Bounded in-memory thumbnail cache with off-main-thread CGImageSource downsampling.
/// Prevents full-resolution camera photos (40+ MB RGBA each) from blowing up RAM in feeds.
/// Passes Sendable `CGImage` across actor boundaries for strict Swift 6 concurrency compliance.
@MainActor
final class ImageThumbnailCache {
    static let shared = ImageThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 240
        c.totalCostLimit = 32 * 1024 * 1024 // 32 MB memory cap
        return c
    }()

    func cachedImage(for key: String) -> NSImage? {
        cache.object(forKey: key as NSString)
    }

    func clearMemory() {
        cache.removeAllObjects()
    }

    /// Downsamples an image file off the main thread using ImageIO without decoding the full bitmap.
    func downsample(url: URL, cacheKey: String, maxPixelSize: Int = 228) async -> NSImage? {
        if let hit = cachedImage(for: cacheKey) {
            return hit
        }
        let cgImage = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            Self.decodeDownsampledCGImage(url: url, maxPixelSize: maxPixelSize)
        }.value
        let image: NSImage?
        if let cgImage {
            image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            let cost = max(1024, cgImage.bytesPerRow * cgImage.height)
            cache.setObject(image!, forKey: cacheKey as NSString, cost: cost)
        } else {
            image = NSImage(contentsOf: url)
        }
        return image
    }

    nonisolated static func decodeDownsampledCGImage(url: URL, maxPixelSize: Int) -> CGImage? {
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(32, maxPixelSize),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    nonisolated static func decodeDownsampled(url: URL, maxPixelSize: Int) -> NSImage? {
        if let cgImage = decodeDownsampledCGImage(url: url, maxPixelSize: maxPixelSize) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(contentsOf: url)
    }
}

/// Local disk cache for media attachments with in-flight download deduplication,
/// throttled LRU pruning, and automatic presigned-URL refresh fallback.
actor MediaCache {
    static let maxDiskBytes: Int64 = 500 * 1024 * 1024
    private static let pruneWriteThreshold = 10
    private static let pruneByteThreshold: Int64 = 20 * 1024 * 1024

    private let cacheDir: URL
    private let fm = FileManager.default
    private let session: URLSession
    private var inFlight: [String: Task<URL, Error>] = [:]
    private var writesSincePrune = 0
    private var bytesSincePrune: Int64 = 0

    init(directory: URL? = nil, session: URLSession = AimoAPI.defaultSession) {
        let base = directory
            ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
                .appendingPathComponent("plus.aimo.notes.mac", isDirectory: true)
                .appendingPathComponent("media", isDirectory: true)
        self.cacheDir = base
        self.session = session
    }

    private func fileURL(for attachment: Attachment) -> URL {
        let safeId = attachment.attachmentId.replacingOccurrences(
            of: #"[^A-Za-z0-9_-]"#, with: "_", options: .regularExpression)
        let ext = (attachment.filename as NSString).pathExtension
        let name = ext.isEmpty ? safeId : "\(safeId).\(ext)"
        return cacheDir.appendingPathComponent(name)
    }

    func cachedFileURL(for attachment: Attachment) -> URL? {
        let dest = fileURL(for: attachment)
        return fm.fileExists(atPath: dest.path) ? dest : nil
    }

    func fetchLocalFile(for attachment: Attachment, api: AimoAPI) async throws -> URL {
        let dest = fileURL(for: attachment)
        if fm.fileExists(atPath: dest.path) {
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
            return dest
        }

        // Deduplicate concurrent downloads for the same attachmentId (e.g. feed card + detail pane)
        let key = attachment.attachmentId
        if let existing = inFlight[key] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            try await self.downloadAndStore(attachment: attachment, dest: dest, api: api)
        }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await task.value
    }

    private func downloadAndStore(attachment: Attachment, dest: URL, api: AimoAPI) async throws -> URL {
        try fm.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        if fm.fileExists(atPath: dest.path) {
            return dest
        }

        // 1. Try direct/presigned URL first
        if let directURL = AimoProtocol.resolveMediaURL(attachment.url, origin: api.origin),
           let data = try? await downloadDirect(directURL, api: api), !data.isEmpty {
            try writeData(data, to: dest)
            recordWrite(bytes: Int64(data.count))
            return dest
        }

        // 2. Refresh attachment metadata (fresh presigned URL) or fallback to authenticated download proxy
        if let refreshed = try? await api.getAttachment(attachmentId: attachment.attachmentId),
           let freshURL = AimoProtocol.resolveMediaURL(refreshed.url, origin: api.origin),
           let data = try? await downloadDirect(freshURL, api: api), !data.isEmpty {
            try writeData(data, to: dest)
            recordWrite(bytes: Int64(data.count))
            return dest
        }

        let proxyData = try await api.downloadAttachment(attachmentId: attachment.attachmentId)
        try writeData(proxyData, to: dest)
        recordWrite(bytes: Int64(proxyData.count))
        return dest
    }

    func fetchImageFileURL(for attachment: Attachment, api: AimoAPI) async -> URL? {
        try? await fetchLocalFile(for: attachment, api: api)
    }

    private func downloadDirect(_ url: URL, api: AimoAPI) async throws -> Data {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        // Attach Bearer header only when hitting the same Aimo origin
        if let originHost = URL(string: api.origin)?.host?.lowercased(),
           url.host?.lowercased() == originHost, !api.token.isEmpty {
            req.setValue("Bearer \(api.token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw AimoError.invalidResponse((response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        return data
    }

    private func writeData(_ data: Data, to destination: URL) throws {
        let tmp = destination.deletingLastPathComponent()
            .appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tmp, options: .atomic)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: tmp)
        } else {
            try fm.moveItem(at: tmp, to: destination)
        }
    }

    private func recordWrite(bytes: Int64) {
        writesSincePrune += 1
        bytesSincePrune += bytes
        if writesSincePrune >= Self.pruneWriteThreshold || bytesSincePrune >= Self.pruneByteThreshold {
            writesSincePrune = 0
            bytesSincePrune = 0
            pruneIfNeeded()
        }
    }

    func currentDiskUsageBytes() -> Int64 {
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDir, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]
        ) else { return 0 }
        return files.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    func clearAll() async {
        await MainActor.run {
            ImageThumbnailCache.shared.clearMemory()
        }
        try? fm.removeItem(at: cacheDir)
        writesSincePrune = 0
        bytesSincePrune = 0
    }

    private func pruneIfNeeded() {
        guard let files = try? fm.contentsOfDirectory(
            at: cacheDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        var entries: [(url: URL, size: Int64, date: Date)] = files.map { url in
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return (
                url: url,
                size: Int64(values?.fileSize ?? 0),
                date: values?.contentModificationDate ?? .distantPast
            )
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.size }
        guard total > Self.maxDiskBytes else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries where total > Self.maxDiskBytes * 4 / 5 {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
