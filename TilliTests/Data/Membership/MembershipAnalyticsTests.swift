//
//  MembershipAnalyticsTests.swift
//  TilliTests
//
//  會員的兩個使用統計事件：名稱與參數。
//

import XCTest
@testable import Tilli

final class MembershipAnalyticsTests: XCTestCase {

    func testPaywallShownEventNameAndSource() {
        let event = MembershipAnalyticsEvent.paywallShown(source: MembershipFeature.voidTransaction.analyticsSource)
        XCTAssertEqual(event.name, "paywall_shown")
        XCTAssertEqual(event.parameters, ["source": "void"])
    }

    func testPaywallOpenedFromSettings() {
        XCTAssertEqual(MembershipAnalyticsEvent.paywallShown(reason: nil).parameters, ["source": "settings"])
        XCTAssertEqual(MembershipAnalyticsEvent.paywallShown(reason: .backfill).parameters, ["source": "backfill"])
    }

    func testPurchaseSuccessCarriesOnlyPlan() {
        XCTAssertEqual(MembershipAnalyticsEvent.purchaseSuccess(plan: .mockYearly).name, "purchase_success")
        XCTAssertEqual(MembershipAnalyticsEvent.purchaseSuccess(plan: .mockYearly).parameters, ["plan": "yearly"])
        XCTAssertEqual(MembershipAnalyticsEvent.purchaseSuccess(plan: .mockMonthly).parameters, ["plan": "monthly"])
    }

    func testEverySourceStringIsUnique() {
        let sources = MembershipFeature.allCases.map(\.analyticsSource)
        XCTAssertEqual(Set(sources).count, MembershipFeature.allCases.count)
        XCTAssertFalse(sources.contains(""))
        XCTAssertFalse(sources.contains("settings"))
    }
}
