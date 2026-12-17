//
//  RewardedAdPlayerTests.swift
//  TilliTests
//
//  看廣告之前的順序：有網路才問追蹤、只問一次；預先載入只給問過追蹤、確定不是會員的人。
//

import XCTest
@testable import Tilli

@MainActor
final class RewardedAdPlayerTests: XCTestCase {

    private let source = FakeRewardedAdSource()
    private let tracking = FakeTrackingPermission()
    private var isOnline = true

    private func makePlayer() -> RewardedAdPlayer {
        RewardedAdPlayer(source: source, tracking: tracking, isOnline: { [unowned self] in isOnline })
    }

    func testAsksForTrackingOnlyTheFirstTime() async {
        let player = makePlayer()
        let first = await player.prepare()
        let second = await player.prepare()
        XCTAssertTrue(first)
        XCTAssertTrue(second)
        XCTAssertEqual(tracking.requestCount, 1)
    }

    func testOfflineNeitherAsksNorLoads() async {
        isOnline = false
        let canWatch = await makePlayer().prepare()
        XCTAssertFalse(canWatch)
        XCTAssertEqual(tracking.requestCount, 0)
        XCTAssertEqual(source.loads, [])
    }

    func testPreloadsBothFormatsForNonMembersWhoWereAsked() async {
        tracking.isDecided = true
        await makePlayer().preload(status: .none)
        XCTAssertEqual(Set(source.loads), Set(AdFormat.allCases))
    }

    func testNeverPreloadsBeforeAskingForTracking() async {
        await makePlayer().preload(status: .none)
        XCTAssertEqual(source.loads, [])
        XCTAssertEqual(tracking.requestCount, 0)
    }

    func testNeverPreloadsForMembersOrUnknownStatus() async {
        tracking.isDecided = true
        for status in [MembershipStatus.unknown, .member(renewsAt: .distantFuture), .trial(until: .distantFuture)] {
            await makePlayer().preload(status: status)
        }
        XCTAssertEqual(source.loads, [])
    }

    func testFormatFollowsTheReward() {
        XCTAssertEqual(AdReward.once.adFormat, .rewardedInterstitial, "只有這種允許倒數後自動播")
        XCTAssertEqual(AdReward.timed(.seconds(300)).adFormat, .rewarded)
    }
}
