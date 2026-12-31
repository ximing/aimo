import CoreGraphics
import Foundation
import XCTest
@testable import AimoMac

@MainActor
final class WidgetTests: XCTestCase {
    func testWidgetCardsDeduplicateAndCapAtTwelve() {
        let otdItems = (1...6).map { i in
            OnThisDayItem(memoId: "m-\(i)", content: "往年今日 \(i)", createdAt: 1_700_000_000_000, year: 2024)
        }
        let otd = OnThisDayResponse(items: otdItems, total: 6, todayMonthDay: "12-31", dueCount: 4)

        // Include duplicates m-1, m-2 plus 10 more recommendations
        let recs = [1, 2, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16].map { i in
            Memo(memoId: "m-\(i)", uid: "u1", content: "推荐 \(i)", type: "text", createdAt: 1_700_000_000_000, updatedAt: 1_700_000_000_000)
        }

        let cards = AppCoordinator.buildWidgetCards(onThisDay: otd, recommendations: recs)
        XCTAssertEqual(cards.count, 12)
        XCTAssertEqual(Set(cards.map(\.memoId)).count, 12)
        XCTAssertEqual(cards[0].badge, "2024 年今日")
        XCTAssertEqual(cards[6].badge, "每日推荐")
    }

    func testWidgetPlacementFallsBackWhenExternalMonitorDisconnected() {
        let primary = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let external = CGRect(x: 1512, y: 0, width: 2560, height: 1440)

        let savedOnExternal = WidgetPlacement.encode(CGRect(x: 2000, y: 800, width: 336, height: 296))

        // While external monitor is connected, keep its saved coordinates
        let onExternal = WidgetPlacement.resolveFrame(saved: savedOnExternal, screens: [primary, external])
        XCTAssertEqual(onExternal.origin.x, 2000)
        XCTAssertEqual(onExternal.origin.y, 800)

        // After external monitor disconnects, pull back inside primary screen
        let afterDisconnect = WidgetPlacement.resolveFrame(saved: savedOnExternal, screens: [primary])
        XCTAssertTrue(primary.contains(afterDisconnect))
    }

    func testSignOutClearsWidgetSnapshotAndDraft() async {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("aimo-widget-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let app = AppCoordinator(baseStorageDirectory: tempDir, persistPreferences: false)
        app.activateSession(
            StoredSession(origin: "https://aimo.plus", token: "tok", user: UserInfo(uid: "u1", email: "a@b.c", nickname: "Demo")),
            persistToKeychain: false
        )
        app.widgetSnapshot = WidgetSnapshot(
            dayKey: "2026-12-31", uid: "u1", dueCount: 3,
            cards: [WidgetReviewCard(memoId: "m1", badge: "每日推荐", dateText: "昨天", snippet: "私密片段")],
            updatedAt: 100
        )
        app.updateWidgetDraft("未提交草稿")

        app.handleSessionExpired()
        XCTAssertNil(app.session)
        XCTAssertNil(app.widgetSnapshot)
        XCTAssertEqual(app.widgetDraftText, "")
    }
}
