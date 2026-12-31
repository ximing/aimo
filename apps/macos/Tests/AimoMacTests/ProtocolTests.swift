import AppKit
import Foundation
import XCTest
@testable import AimoMac

final class ProtocolTests: XCTestCase {
    func testOriginNormalizationAndSecurity() throws {
        XCTAssertEqual(try AimoProtocol.normalizedOrigin("https://aimo.plus/"), "https://aimo.plus")
        XCTAssertEqual(try AimoProtocol.normalizedOrigin("https://AIMO.PLUS:8443"), "https://aimo.plus:8443")
        XCTAssertEqual(try AimoProtocol.normalizedOrigin("http://localhost:5173"), "http://localhost:5173")
        XCTAssertEqual(try AimoProtocol.normalizedOrigin("http://127.0.0.1:3000"), "http://127.0.0.1:3000")

        XCTAssertThrowsError(try AimoProtocol.normalizedOrigin("http://aimo.plus"))
        XCTAssertThrowsError(try AimoProtocol.normalizedOrigin("https://user:pass@aimo.plus"))
        XCTAssertThrowsError(try AimoProtocol.normalizedOrigin("javascript:alert(1)"))
        XCTAssertThrowsError(try AimoProtocol.normalizedOrigin("https://aimo.plus?x=1"))
    }

    func testStrictOidcCallbackExtraction() {
        XCTAssertEqual(
            AimoProtocol.extractOidcCode(from: URL(string: "aimomac://auth/callback?code=87654321")),
            "87654321"
        )
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "aimonotes://auth/callback?code=12345678")))
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "https://aimo.plus/auth/callback?code=12345678")))
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "aimomac://auth/callback?code=1234")))
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "aimomac://auth/callback?code=12345678&extra=1")))
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "aimomac://auth/callback?error=oidc_failed")))
        XCTAssertNil(AimoProtocol.extractOidcCode(from: URL(string: "aimomac://evil/callback?code=12345678")))
    }

    func testEnvelopeDecodingSemantics() throws {
        struct Payload: Decodable, Equatable { let ok: Bool }

        let okJSON = Data(#"{"code":0,"data":{"ok":true}}"#.utf8)
        XCTAssertEqual(try AimoProtocol.decodeEnvelope(Payload.self, status: 200, data: okJSON), Payload(ok: true))

        XCTAssertThrowsError(try AimoProtocol.decodeEnvelope(Payload.self, status: 401, data: Data())) { err in
            XCTAssertEqual(err as? AimoError, .expired)
        }

        let expiredJSON = Data(#"{"code":1004,"msg":"token expired"}"#.utf8)
        XCTAssertThrowsError(try AimoProtocol.decodeEnvelope(Payload.self, status: 200, data: expiredJSON)) { err in
            XCTAssertEqual(err as? AimoError, .expired)
        }

        let conflictJSON = Data(#"{"code":409,"msg":"conflict"}"#.utf8)
        XCTAssertThrowsError(try AimoProtocol.decodeEnvelope(Payload.self, status: 409, data: conflictJSON)) { err in
            XCTAssertEqual(err as? AimoError, .writeConflict)
        }

        let missingJSON = Data(#"{"code":3,"msg":"not found"}"#.utf8)
        XCTAssertThrowsError(try AimoProtocol.decodeEnvelope(Payload.self, status: 404, data: missingJSON)) { err in
            XCTAssertEqual(err as? AimoError, .missingResource("not found"))
        }
    }

    func testTransportErrorClassification() {
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        if case .networkUnreachable = AimoProtocol.classifyTransportError(offline) {
            // expected
        } else {
            XCTFail("Offline error should be classified as networkUnreachable")
        }

        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        if case .networkUncertain = AimoProtocol.classifyTransportError(timeout) {
            // expected
        } else {
            XCTFail("Timeout should be classified as networkUncertain so we do not blindly retry")
        }
    }

    func testMarkdownBlockParserAndHashtagLinkifier() {
        let md = """
        # 标题一
        > 引用说明
        - [x] 已完成事项
        - [ ] 未完成事项
        - 普通列表

        ```swift
        let x = 1
        ```

        正文含 #SwiftUI 标签
        """
        let blocks = MarkdownParser.parseBlocks(md)
        XCTAssertEqual(blocks.count, 7)
        XCTAssertEqual(blocks[0], .heading(1, "标题一"))
        XCTAssertEqual(blocks[1], .quote("引用说明"))
        XCTAssertEqual(blocks[2], .checklist(true, "已完成事项"))
        XCTAssertEqual(blocks[3], .checklist(false, "未完成事项"))
        XCTAssertEqual(blocks[4], .bullet("普通列表"))
        XCTAssertEqual(blocks[5], .codeBlock("swift", "let x = 1"))

        let linked = MarkdownParser.linkifyHashtags("学习 #SwiftUI 和 #架构设计")
        XCTAssertTrue(linked.contains("[#SwiftUI](aimotag://SwiftUI)"))
        XCTAssertTrue(linked.contains("#架构设计"))
    }

    func testShareURLPreviewTruncationAndThumbnailDownsampling() throws {
        XCTAssertEqual(
            AimoProtocol.shareURL(for: "memo_123", origin: "https://aimo.plus/"),
            "https://aimo.plus/share/memo_123"
        )

        let hugeText = (1...120).map { "第 \($0) 行正文内容，包含 #性能测试 标签" }.joined(separator: "\n")
        let snippet = MarkdownParser.previewSnippet(hugeText, maxLines: 14, maxChars: 1200)
        XCTAssertLessThan(snippet.count, hugeText.count)
        XCTAssertEqual(MarkdownParser.cachedBlocks(for: snippet), MarkdownParser.parseBlocks(snippet))

        // Generate a real 1200x900 PNG and verify ImageIO downsamples it to <= 228px
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 900,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        let png = rep.representation(using: .png, properties: [:])!
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("aimo-thumb-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try png.write(to: tmp)

        let thumb = ImageThumbnailCache.decodeDownsampled(url: tmp, maxPixelSize: 228)
        XCTAssertNotNil(thumb)
        if let thumb {
            XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 229)
        }
    }

    func testChecklistToggleExportAndUpdateSemver() {
        let md = """
        ```md
        - [ ] code block checkbox should be ignored
        ```
        - [ ] 第一项
        - [x] 第二项
        """
        let toggled0 = MarkdownParser.togglingChecklistItem(in: md, at: 0)
        XCTAssertTrue(toggled0?.contains("- [ ] code block checkbox should be ignored") == true)
        XCTAssertTrue(toggled0?.contains("- [x] 第一项") == true)

        let toggled1 = MarkdownParser.togglingChecklistItem(in: md, at: 1)
        XCTAssertTrue(toggled1?.contains("- [ ] 第二项") == true)

        let memo = Memo(
            memoId: "m-exp-1", uid: "u1", content: "导出正文", type: "text",
            categoryId: "c1", attachments: nil,
            tags: [Tag(tagId: "t1", name: "Swift", color: nil, usageCount: 1)],
            isPublic: false, createdAt: 1_700_000_000_000, updatedAt: 1_700_000_000_000,
            source: "https://aimo.plus"
        )
        let exported = MarkdownExportLogic.exportMemo(memo, categoryName: "研发")
        XCTAssertTrue(exported.contains("category: 研发"))
        XCTAssertTrue(exported.contains("tags: [Swift]"))
        XCTAssertTrue(exported.contains("source: https://aimo.plus"))
        XCTAssertTrue(exported.contains("导出正文"))

        XCTAssertTrue(UpdateChecker.isVersion("1.1.0", newerThan: "1.0.0"))
        XCTAssertTrue(UpdateChecker.isVersion("1.0.2", newerThan: "1.0.1"))
        XCTAssertFalse(UpdateChecker.isVersion("1.0.0", newerThan: "1.0.0"))
        XCTAssertFalse(UpdateChecker.isVersion("0.9.9", newerThan: "1.0.0"))
        XCTAssertEqual(UpdateChecker.normalizeVersion("v1.2.3"), "1.2.3")

        // Verify rolling `desktop` tag extracts real version from native DMG or release title
        XCTAssertEqual(
            UpdateChecker.extractVersion(
                tagName: "desktop",
                releaseName: "AIMO Desktop 0.9.14",
                assetNames: ["AIMO-0.9.14-darwin-aarch64.dmg", "AIMO-Native-0.9.15-macos-aarch64.dmg"]
            ),
            "0.9.15"
        )
        XCTAssertEqual(
            UpdateChecker.extractVersion(
                tagName: "desktop",
                releaseName: "AIMO Desktop 0.9.14",
                assetNames: ["AIMO-0.9.14-darwin-aarch64.dmg"]
            ),
            "0.9.14"
        )
        XCTAssertFalse(UpdateChecker.isVersion("desktop", newerThan: "0.9.14"))
    }
}
