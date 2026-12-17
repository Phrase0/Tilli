//
//  FeatureGateTests.swift
//  TilliTests
//
//  每個會員功能 × 每種會員狀態 × 看廣告得到的通行；傳給 ViewModel 的 FeatureAccess 讀的是當下狀態。
//

import XCTest
@testable import Tilli

final class FeatureGateTests: XCTestCase {

    private let date = Date(timeIntervalSince1970: 1_800_000_000)

    func testNonMembersAreRefusedEveryFeature() {
        for status in [MembershipStatus.unknown, .none, .expired] {
            for feature in MembershipFeature.allCases {
                XCTAssertFalse(FeatureGate.isAllowed(feature, status: status, passes: []), "\(feature) \(status)")
            }
        }
    }

    func testActiveMembersAreAllowedEveryFeature() {
        for status in [MembershipStatus.trial(until: date), .member(renewsAt: date),
                       .cancelledActive(until: date), .gracePeriod(until: date)] {
            for feature in MembershipFeature.allCases {
                XCTAssertTrue(FeatureGate.isAllowed(feature, status: status, passes: []), "\(feature) \(status)")
            }
        }
    }

    func testMemberFeaturesAreExactlyTheAgreedFive() {
        XCTAssertEqual(MembershipFeature.allCases,
                       [.backfill, .voidTransaction, .exportReport, .productPerformance, .salesAnalytics])
    }

    func testLiveAccessFollowsTheCurrentStatus() {
        var status = MembershipStatus.none
        let access = FeatureAccess.live(status: { status }, passes: { [] }, consume: { _ in })
        XCTAssertFalse(access.isAllowed(.salesAnalytics))
        status = .member(renewsAt: date)
        XCTAssertTrue(access.isAllowed(.salesAnalytics))
        status = .expired
        XCTAssertFalse(access.isAllowed(.salesAnalytics))
    }

    // MARK: - 看廣告得到的通行

    func testPassAllowsOnlyItsOwnFeature() {
        for pass in MembershipFeature.allCases {
            for feature in MembershipFeature.allCases {
                for status in [MembershipStatus.unknown, .none, .expired] {
                    XCTAssertEqual(FeatureGate.isAllowed(feature, status: status, passes: [pass]), feature == pass,
                                   "\(pass) 的通行用在 \(feature)")
                }
            }
        }
    }

    func testAdsAreOnlyForKnownNonMembers() {
        XCTAssertTrue(FeatureGate.canWatchAd(status: .none))
        XCTAssertTrue(FeatureGate.canWatchAd(status: .expired))
        for status in [MembershipStatus.unknown, .trial(until: date), .member(renewsAt: date), .confirmingRenewal(until: date),
                       .cancelledActive(until: date), .gracePeriod(until: date)] {
            XCTAssertFalse(FeatureGate.canWatchAd(status: status), "\(status)")
        }
    }

    func testMemberActionsDoNotUseUpThePass() {
        var status = MembershipStatus.member(renewsAt: date)
        var used: [MembershipFeature] = []
        let access = FeatureAccess.live(status: { status }, passes: { [.voidTransaction] }, consume: { used.append($0) })
        access.consume(.voidTransaction)
        XCTAssertEqual(used, [])
        status = .none
        XCTAssertTrue(access.isAllowed(.voidTransaction))
        access.consume(.voidTransaction)
        XCTAssertEqual(used, [.voidTransaction])
    }

    func testRewardPerFeature() {
        for feature in [MembershipFeature.backfill, .voidTransaction, .exportReport] {
            XCTAssertEqual(feature.adReward, .once, "\(feature)")
        }
        for feature in [MembershipFeature.productPerformance, .salesAnalytics] {
            XCTAssertEqual(feature.adReward, .timed(.seconds(300)), "\(feature)")
        }
    }
}
