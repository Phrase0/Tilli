//
//  MembershipCardContentTests.swift
//  TilliTests
//
//  會員卡依會員狀態顯示的標籤、說明與按鈕。
//

import XCTest
@testable import Tilli

final class MembershipCardContentTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func content(_ status: MembershipStatus) -> MembershipCardContent {
        MembershipCardContent(status: status, now: now)
    }

    func testOnlyNonMembersGoToThePaywall() {
        let end = now.addingTimeInterval(86_400)
        for status in [MembershipStatus.unknown, .none, .expired] {
            XCTAssertTrue(content(status).opensPaywall, "\(status)")
        }
        for status in [MembershipStatus.trial(until: end), .member(renewsAt: end), .cancelledActive(until: end), .gracePeriod(until: end)] {
            XCTAssertFalse(content(status).opensPaywall, "\(status)")
        }
    }

    func testNeverSubscribedHasNoPill() {
        XCTAssertNil(content(.none).pillKey)
        XCTAssertEqual(content(.none).buttonKey, "membershipLearnMore")
    }

    func testPillPerStatus() {
        let end = now.addingTimeInterval(86_400)
        XCTAssertEqual(content(.trial(until: end)).pillKey, "membershipPillTrial")
        XCTAssertEqual(content(.member(renewsAt: end)).pillKey, "membershipPillMember")
        XCTAssertEqual(content(.confirmingRenewal(until: end)).pillKey, "membershipPillMember")
        XCTAssertEqual(content(.cancelledActive(until: end)).pillKey, "membershipPillEnding")
        XCTAssertEqual(content(.gracePeriod(until: end)).pillKey, "membershipPillPayment")
        XCTAssertEqual(content(.expired).pillKey, "membershipPillExpired")
    }

    func testConfirmingRenewalDoesNotShowADate() {
        let content = content(.confirmingRenewal(until: now.addingTimeInterval(86_400)))
        XCTAssertEqual(content.message, String.localized("membershipConfirmingRenewal"))
        XCTAssertFalse(content.opensPaywall)
    }

    func testDetailDatePerStatus() {
        let end = now.addingTimeInterval(86_400)
        XCTAssertEqual(content(.trial(until: end)).dateTitleKey, "membershipDateTrialEnds")
        XCTAssertEqual(content(.member(renewsAt: end)).dateTitleKey, "membershipDateRenews")
        XCTAssertEqual(content(.cancelledActive(until: end)).dateTitleKey, "membershipDateEnds")
        XCTAssertEqual(content(.gracePeriod(until: end)).dateTitleKey, "membershipDateEnds")
        XCTAssertEqual(content(.member(renewsAt: end)).dateText, DateFormatter.standardDate.string(from: end))
        // 確認續訂中的日期是緩衝結束，不是到期或續訂日
        for status in [MembershipStatus.unknown, .none, .expired, .confirmingRenewal(until: end)] {
            XCTAssertNil(content(status).dateText, "\(status)")
        }
    }

    func testTrialDaysRoundUp() {
        XCTAssertEqual(MembershipCardContent.daysLeft(until: now.addingTimeInterval(4 * 86_400 + 60), now: now), 5)
        XCTAssertEqual(MembershipCardContent.daysLeft(until: now.addingTimeInterval(5 * 86_400), now: now), 5)
        XCTAssertEqual(MembershipCardContent.daysLeft(until: now.addingTimeInterval(60), now: now), 1)
    }
}
