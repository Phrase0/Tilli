//
//  MembershipStatusTests.swift
//  TilliTests
//
//  會員狀態由訂閱資料推導：六種狀態、到期瞬間的邊界，以及哪些狀態算會員。
//

import XCTest
@testable import Tilli

final class MembershipStatusTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var later: Date { now.addingTimeInterval(5 * 86_400) }

    private func derive(expiration: Date? = nil, trial: Bool = false, renew: Bool = true,
                        phase: RenewalPhase = .subscribed) -> MembershipStatus {
        .derive(from: EntitlementSnapshot(expiration: expiration ?? later, isInTrial: trial,
                                          willAutoRenew: renew, phase: phase), now: now)
    }

    func testNilSnapshotIsNone() {
        XCTAssertEqual(MembershipStatus.derive(from: nil, now: now), .none)
    }

    func testSubscribedInTrialWillRenewIsTrial() {
        XCTAssertEqual(derive(trial: true), .trial(until: later))
    }

    func testSubscribedPaidWillRenewIsMember() {
        XCTAssertEqual(derive(), .member(renewsAt: later))
    }

    func testSubscribedButCancelledIsCancelledActive() {
        XCTAssertEqual(derive(renew: false), .cancelledActive(until: later))
        XCTAssertEqual(derive(trial: true, renew: false), .cancelledActive(until: later), "試用期內取消也能用到試用結束")
    }

    func testGracePeriodIsEntitledGracePeriod() {
        let status = derive(expiration: now.addingTimeInterval(-60), phase: .inGracePeriod)
        XCTAssertEqual(status, .gracePeriod(until: now.addingTimeInterval(-60)), "原到期日已過，寬限期內仍是會員")
        XCTAssertTrue(status.isEntitled)
    }

    func testBillingRetryIsExpired() {
        XCTAssertEqual(derive(phase: .inBillingRetry), .expired)
    }

    func testRevokedIsExpired() {
        XCTAssertEqual(derive(phase: .revoked), .expired)
    }

    func testExpiredPhaseIsExpired() {
        XCTAssertEqual(derive(phase: .expired), .expired)
    }

    func testSubscribedButExpirationNotAfterNowIsExpired() {
        XCTAssertEqual(derive(expiration: now), .expired)
        XCTAssertEqual(derive(expiration: now.addingTimeInterval(-1)), .expired)
        XCTAssertEqual(derive(expiration: now.addingTimeInterval(1)), .member(renewsAt: now.addingTimeInterval(1)))
    }

    func testOnlyActiveStatusesAreEntitled() {
        for status in [MembershipStatus.trial(until: later), .member(renewsAt: later),
                       .cancelledActive(until: later), .gracePeriod(until: later)] {
            XCTAssertTrue(status.isEntitled, "\(status)")
        }
        for status in [MembershipStatus.unknown, .none, .expired] {
            XCTAssertFalse(status.isEntitled, "\(status)")
        }
    }
}
