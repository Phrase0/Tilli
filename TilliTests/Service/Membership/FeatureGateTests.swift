//
//  FeatureGateTests.swift
//  TilliTests
//
//  每個會員功能 × 每種會員狀態的放行與拒絕；傳給 ViewModel 的 FeatureAccess 讀的是當下狀態。
//

import XCTest
@testable import Tilli

final class FeatureGateTests: XCTestCase {

    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    func testNonMembersAreRefusedEveryFeature() {
        for status in [MembershipStatus.unknown, .none, .expired] {
            for feature in MembershipFeature.allCases {
                XCTAssertFalse(FeatureGate.isAllowed(feature, status: status), "\(feature) \(status)")
            }
        }
    }

    func testActiveMembersAreAllowedEveryFeature() {
        for status in [MembershipStatus.trial(until: date), .member(renewsAt: date),
                       .cancelledActive(until: date), .gracePeriod(until: date)] {
            for feature in MembershipFeature.allCases {
                XCTAssertTrue(FeatureGate.isAllowed(feature, status: status), "\(feature) \(status)")
            }
        }
    }

    func testMemberFeaturesAreExactlyTheAgreedFive() {
        XCTAssertEqual(MembershipFeature.allCases,
                       [.backfill, .voidTransaction, .exportReport, .productPerformance, .salesAnalytics])
    }

    func testLiveAccessFollowsTheCurrentStatus() {
        var status = MembershipStatus.none
        let access = FeatureAccess.live(status: { status })
        XCTAssertFalse(access.isAllowed(.salesAnalytics))
        status = .member(renewsAt: date)
        XCTAssertTrue(access.isAllowed(.salesAnalytics))
        status = .expired
        XCTAssertFalse(access.isAllowed(.salesAnalytics))
    }
}
