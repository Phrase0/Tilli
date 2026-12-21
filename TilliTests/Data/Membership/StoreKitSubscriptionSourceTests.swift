//
//  StoreKitSubscriptionSourceTests.swift
//  TilliTests
//
//  「這個帳號沒有訂閱紀錄」能不能相信。購買流程在 Xcode 手動測。
//

import XCTest
@testable import Tilli

@MainActor
final class StoreKitSubscriptionSourceTests: XCTestCase {

    func testEmptyHistoryIsTrustedExceptNonGregorianCalendarOnOldSystems() {
        typealias Source = StoreKitSubscriptionSource
        XCTAssertTrue(Source.canTrustEmptyHistory(calendar: .gregorian, readsAllCalendars: false))
        XCTAssertTrue(Source.canTrustEmptyHistory(calendar: .iso8601, readsAllCalendars: false))
        XCTAssertFalse(Source.canTrustEmptyHistory(calendar: .republicOfChina, readsAllCalendars: false))
        XCTAssertTrue(Source.canTrustEmptyHistory(calendar: .republicOfChina, readsAllCalendars: true))
    }
}
