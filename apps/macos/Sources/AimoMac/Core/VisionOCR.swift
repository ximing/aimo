import CoreGraphics
import Foundation
import Vision

/// On-device macOS Vision OCR executed entirely off the main thread directly from file URL
/// (zero main-thread NSImage decoding and half the peak bitmap memory).
enum VisionOCR {
    static func recognizeText(from imageURL: URL) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: imageURL.path) else {
                throw AimoError.storage("无法读取图片文件用于本机识字。")
            }
            let request = makeRequest()
            let handler = VNImageRequestHandler(url: imageURL, options: [:])
            try handler.perform([request])
            return extractText(from: request)
        }.value
    }

    static func recognizeText(from cgImage: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let request = makeRequest()
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try handler.perform([request])
            return extractText(from: request)
        }.value
    }

    private static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        return request
    }

    private static func extractText(from request: VNRecognizeTextRequest) -> String {
        let lines = (request.results ?? []).compactMap { observation in
            observation.topCandidates(1).first?.string
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
