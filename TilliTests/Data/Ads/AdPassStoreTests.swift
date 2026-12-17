//
//  AdPassStoreTests.swift
//  TilliTests
//
//  看完廣告得到的通行：一次型用掉就沒了、不累積；計時型五分鐘到就結束並通知畫面；功能各自分開。
//

import XCTest
import Combine
@testable import Tilli

@MainActor
final class AdPassStoreTests: XCTestCase {

    private let start = ContinuousClock.now
    private var elapsed: Duration = .zero

    private func makeStore() -> AdPassStore {
        AdPassStore(now: { [unowned self] in start + elapsed })
    }

    func testOnePassIsUsedOnce() {
        let store = makeStore()
        XCTAssertTrue(store.current.isEmpty)
        store.grant(.voidTransaction)
        XCTAssertEqual(store.current, [.voidTransaction])
        XCTAssertEqual(store.active, [.voidTransaction])
        store.consume(.voidTransaction)
        XCTAssertTrue(store.current.isEmpty)
        XCTAssertTrue(store.active.isEmpty)
    }

    func testPassesDoNotAccumulate() {
        let store = makeStore()
        store.grant(.exportReport)
        store.grant(.exportReport)
        store.consume(.exportReport)
        XCTAssertTrue(store.current.isEmpty)
    }

    func testConsumingOneFeatureLeavesTheOthers() {
        let store = makeStore()
        store.grant(.exportReport)
        store.grant(.backfill)
        store.consume(.voidTransaction)
        store.consume(.backfill)
        XCTAssertEqual(store.current, [.exportReport])
    }

    func testOncePassHasNoTimeLimit() {
        let store = makeStore()
        store.grant(.backfill)
        elapsed = .seconds(86_400)
        XCTAssertEqual(store.current, [.backfill])
        XCTAssertNil(store.remaining(.backfill))
    }

    func testTimedPassEndsExactlyAfterFiveMinutes() {
        let store = makeStore()
        store.grant(.salesAnalytics)
        XCTAssertEqual(store.remaining(.salesAnalytics), .seconds(300))
        elapsed = .milliseconds(299_999)
        XCTAssertEqual(store.current, [.salesAnalytics])
        XCTAssertEqual(store.remaining(.salesAnalytics), .milliseconds(1))
        elapsed = .seconds(300)
        XCTAssertTrue(store.current.isEmpty)
        XCTAssertNil(store.remaining(.salesAnalytics))
    }

    func testConsumeDoesNotEndATimedPass() {
        let store = makeStore()
        store.grant(.productPerformance)
        store.consume(.productPerformance)
        XCTAssertEqual(store.current, [.productPerformance])
    }

    func testFeaturesAreTimedSeparately() {
        let store = makeStore()
        store.grant(.productPerformance)
        elapsed = .seconds(200)
        store.grant(.salesAnalytics)
        elapsed = .seconds(300)
        XCTAssertEqual(store.current, [.salesAnalytics])
        XCTAssertEqual(store.remaining(.salesAnalytics), .seconds(200))
    }

    func testWatchingAgainRestartsTheFiveMinutes() {
        let store = makeStore()
        store.grant(.salesAnalytics)
        elapsed = .seconds(300)
        store.grant(.salesAnalytics)
        XCTAssertEqual(store.remaining(.salesAnalytics), .seconds(300))
    }

    func testExpiryPublishesTheChange() async {
        var offset: Duration = .milliseconds(-299_800)
        let store = AdPassStore(now: { .now + offset })
        store.grant(.salesAnalytics)
        offset = .zero
        let expired = expectation(description: "到期會通知畫面")
        let observer = store.$active.filter(\.isEmpty).first().sink { _ in expired.fulfill() }
        await fulfillment(of: [expired], timeout: 3)
        observer.cancel()
    }
}
