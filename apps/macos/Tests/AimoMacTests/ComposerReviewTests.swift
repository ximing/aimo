import Foundation
import XCTest
@testable import AimoMac

final class ComposerReviewTests: XCTestCase {
    private func sampleMemo(_ id: String, _ content: String) -> Memo {
        Memo(
            memoId: id, uid: "u1", content: content, type: "text",
            isPublic: false, createdAt: 1_700_000_000_000, updatedAt: 1_700_000_000_000
        )
    }

    func testCompositionMoveRemapAndDocumentExport() {
        let m1 = sampleMemo("m1", "第一张卡片\n细节")
        let m2 = sampleMemo("m2", "第二张卡片")
        let m3 = sampleMemo("m3", "第三张卡片")

        let moved = CompositionLogic.moveSource([m1, m2, m3], from: 2, to: 0)
        XCTAssertEqual(moved.map(\.memoId), ["m3", "m1", "m2"])

        // When AI receives [m3, m1, m2] (stable numbers [3, 1, 2]), [1] -> [3], [2] -> [1]
        let remapped = CompositionLogic.remapReferences("结论参考 [1] 与 [2]，补充 [3]。", numbers: [3, 1, 2])
        XCTAssertEqual(remapped, "结论参考 [3] 与 [1]，补充 [2]。")

        let doc = CompositionLogic.documentWithSources(text: "# 组合文章\n正文 [1]", sources: [m1, m2], origin: "https://aimo.plus/")
        XCTAssertTrue(doc.contains("## 参考笔记"))
        XCTAssertTrue(doc.contains("- [1] [第一张卡片](https://aimo.plus/home?memo=m1&view=card)"))
        XCTAssertTrue(doc.contains("- [2] [第二张卡片](https://aimo.plus/home?memo=m2&view=card)"))

        XCTAssertEqual(CompositionLogic.suggestedMarkdownFilename(for: "# 标题/含:非法*字符\n第二行"), "标题含非法字符.md")
        XCTAssertEqual(CompositionLogic.suggestedMarkdownFilename(for: "   "), "组合写作.md")
    }
}
