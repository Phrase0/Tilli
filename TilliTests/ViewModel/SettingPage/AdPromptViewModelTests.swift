//
//  AdPromptViewModelTests.swift
//  TilliTests
//
//  看廣告的流程：載好才倒數、倒數完自動播一次、看完才發通行；
//  看不了就開付費牆並說明原因，離開之後不會再跳出廣告；會員與還沒確認狀態的人完全碰不到廣告。
//

import XCTest
@testable import Tilli

@MainActor
final class AdPromptViewModelTests: XCTestCase {

    private var source: FakeRewardedAdSource!
    private var tracking: FakeTrackingPermission!
    private var clock: ManualClock!
    private var passes: AdPassStore!
    private var status: MembershipStatus = .none
    private var isOnline = true
    private var viewModel: AdPromptViewModel!

    private var player: RewardedAdPlayer!

    override func setUp() async throws {
        try await super.setUp()
        source = FakeRewardedAdSource()
        tracking = FakeTrackingPermission()
        clock = ManualClock()
        passes = AdPassStore()
        player = RewardedAdPlayer(source: source, tracking: tracking, isOnline: { [unowned self] in isOnline })
        viewModel = makeViewModel()
    }

    private func makeViewModel() -> AdPromptViewModel {
        let viewModel = AdPromptViewModel(sleep: { [clock] in await clock!.sleep($0) })
        viewModel.updateDataManagers(player: player, passes: passes, status: { [unowned self] in status })
        return viewModel
    }

    override func tearDown() async throws {
        source.isLoadStuck = false
        source.isPlayStuck = false
        clock.finish()
        await settle()
        viewModel = nil
        try await super.tearDown()
    }

    private func start(_ feature: MembershipFeature) async {
        viewModel.start(feature)
        await settle()
    }

    /// 沒有播過廣告、沒有通行、沒有要接著做的事
    private func assertNothingHappened(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(source.plays, [], file: file, line: line)
        XCTAssertTrue(passes.current.isEmpty, file: file, line: line)
        XCTAssertNil(viewModel.takeUnlocked(), file: file, line: line)
    }

    // MARK: - 一次型：提示頁倒數

    func testCountdownStartsOnlyAfterTheAdIsLoaded() async {
        source.isLoadStuck = true
        await start(.voidTransaction)
        XCTAssertEqual(viewModel.phase, .loading)
        XCTAssertTrue(viewModel.isPresented)
        XCTAssertEqual(tracking.requestCount, 1)
        await clock.advance(seconds: 3)
        XCTAssertEqual(viewModel.phase, .loading)

        source.isLoadStuck = false
        await settle()
        XCTAssertEqual(viewModel.phase, .countdown(5))
        XCTAssertEqual(source.loads, [.rewardedInterstitial])
    }

    func testAdPlaysByItselfAfterFiveSecondsAndUnlocksOnce() async {
        await start(.voidTransaction)
        await clock.advance(seconds: 4)
        XCTAssertEqual(viewModel.phase, .countdown(1))
        XCTAssertEqual(source.plays, [])
        await clock.advance(seconds: 1)
        XCTAssertEqual(source.plays, [.rewardedInterstitial])
        XCTAssertEqual(passes.current, [.voidTransaction])
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
        XCTAssertNil(viewModel.takeUnlocked(), "接著做的事只做一次")
    }

    /// 看完後視窗由程式關閉，SwiftUI 可能再回報一次關閉
    func testASecondCloseDoesNotLoseTheUnlock() async {
        await start(.voidTransaction)
        await clock.advance(seconds: 5)
        viewModel.close()
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
    }

    func testWatchNowPlaysImmediatelyAndOnlyOnce() async {
        source.isPlayStuck = true
        await start(.exportReport)
        viewModel.watchNow()
        viewModel.watchNow()
        await clock.advance(seconds: 10)
        XCTAssertEqual(viewModel.phase, .playing)
        XCTAssertEqual(source.plays, [.rewardedInterstitial])
    }

    func testWatchNowDoesNothingWhileLoading() async {
        source.isLoadStuck = true
        await start(.exportReport)
        viewModel.watchNow()
        await settle()
        XCTAssertEqual(viewModel.phase, .loading)
        assertNothingHappened()
    }

    func testStartingAgainWhileRunningIsIgnored() async {
        await start(.exportReport)
        await start(.exportReport)
        XCTAssertEqual(source.loads.count, 1)
        await clock.advance(seconds: 5)
        XCTAssertEqual(source.plays.count, 1)
    }

    func testCountdownPausesInBackground() async {
        await start(.backfill)
        await clock.advance(seconds: 2)
        viewModel.setActive(false)
        await clock.advance(seconds: 30)
        XCTAssertEqual(viewModel.phase, .countdown(3))
        viewModel.setActive(true)
        await clock.advance(seconds: 2)
        XCTAssertEqual(viewModel.phase, .countdown(1))
        XCTAssertEqual(source.plays, [])
    }

    func testClosingTheAdEarlyGivesNothing() async {
        source.playResult = .notFinished
        await start(.backfill)
        await clock.advance(seconds: 5)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertTrue(passes.current.isEmpty)
        XCTAssertNil(viewModel.takeUnlocked())
    }

    // MARK: - 離開之後不會再跳出廣告

    func testGoingBackDuringTheCountdownStopsTheAd() async {
        await start(.backfill)
        await clock.advance(seconds: 3)
        viewModel.close()
        await clock.advance(seconds: 10)
        XCTAssertFalse(viewModel.isPresented)
        assertNothingHappened()
    }

    func testGoingBackWhileLoadingStopsTheAd() async {
        source.isLoadStuck = true
        await start(.backfill)
        viewModel.close()
        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 20)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(viewModel.phase, .idle)
        assertNothingHappened()
    }

    func testCanStartAgainAfterGoingBack() async {
        await start(.backfill)
        await clock.advance(seconds: 3)
        viewModel.close()
        await start(.backfill)
        XCTAssertEqual(viewModel.phase, .countdown(5))
        await clock.advance(seconds: 5)
        XCTAssertEqual(source.plays.count, 1)
        XCTAssertEqual(viewModel.takeUnlocked(), .backfill)
    }

    // MARK: - 看不了廣告

    func testLoadFailureOpensThePaywallWithTheReason() async {
        source.canLoad = false
        await start(.voidTransaction)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
        XCTAssertTrue(viewModel.isPresented)
        assertNothingHappened()
    }

    func testGivesUpAfterTenSecondsAndDoesNotPlayALateAd() async {
        source.isLoadStuck = true
        await start(.voidTransaction)
        await clock.advance(seconds: 9)
        XCTAssertEqual(viewModel.phase, .loading)
        await clock.advance(seconds: 1)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))

        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 10)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
        assertNothingHappened()
    }

    func testLoadLimitPausesInBackground() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        await clock.advance(seconds: 5)
        viewModel.setActive(false)
        await clock.advance(seconds: 30)
        XCTAssertEqual(viewModel.phase, .loading)
        viewModel.setActive(true)
        await clock.advance(seconds: 4)
        XCTAssertEqual(viewModel.phase, .loading)
        await clock.advance(seconds: 1)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
    }

    // MARK: - 廣告開始播的瞬間把提示頁滑掉

    private func swipeAwayAsTheAdStarts(_ result: AdPlayResult) async {
        source.isPlayStuck = true
        source.playResult = result
        await start(.voidTransaction)
        await clock.advance(seconds: 5)
        viewModel.windowDismissed()
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertNil(viewModel.takeUnlocked(), "廣告還沒看完")
        source.isPlayStuck = false
        await settle()
    }

    func testFinishingTheAdAfterSwipingAwayStillContinues() async {
        await swipeAwayAsTheAdStarts(.earned)
        XCTAssertTrue(viewModel.continuesWithoutWindow)
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
        XCTAssertFalse(viewModel.continuesWithoutWindow)
        XCTAssertEqual(passes.current, [.voidTransaction])
    }

    func testNoPaywallPopsUpAfterSwipingAway() async {
        for result in [AdPlayResult.failed, .notFinished] {
            await swipeAwayAsTheAdStarts(result)
            XCTAssertFalse(viewModel.isPresented, "\(result)")
            XCTAssertEqual(viewModel.phase, .idle, "\(result)")
            XCTAssertFalse(viewModel.continuesWithoutWindow, "\(result)")
            XCTAssertNil(viewModel.takeUnlocked(), "\(result)")
        }
        XCTAssertTrue(passes.current.isEmpty)
    }

    /// 提示頁關閉的動畫中、付費牆疊在上面時，畫面維持倒數的樣子，不變回「正在載入」
    func testPromptKeepsTheCountdownLookWhilePausedOrClosing() async {
        await start(.voidTransaction)
        await clock.advance(seconds: 2)
        viewModel.joinMembership()
        XCTAssertEqual(viewModel.secondsLeft, 3)
        viewModel.closeMembership()
        XCTAssertNil(viewModel.secondsLeft, "回到提示頁重新載入")
        await settle()
        await clock.advance(seconds: 5)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(viewModel.secondsLeft, 1)
    }

    func testLoadingInTimeNeverTimesOutLater() async {
        await start(.voidTransaction)
        viewModel.setActive(false)
        await clock.advance(seconds: 30)
        XCTAssertEqual(viewModel.phase, .countdown(5))
    }

    func testAdThatCannotBeShownOpensThePaywall() async {
        source.playResult = .failed
        await start(.voidTransaction)
        await clock.advance(seconds: 5)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
        XCTAssertTrue(viewModel.isPresented)
        XCTAssertTrue(passes.current.isEmpty)
    }

    /// 例如場次沒有東西可匯出：看完也不能用，所以不播
    func testNoAdWhenThereIsNothingToUseItOn() async {
        viewModel.start(.exportReport, isUsable: false)
        await settle()
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: false))
        XCTAssertEqual(source.loads, [])
        XCTAssertEqual(tracking.requestCount, 0)
    }

    func testOfflineOpensThePaywallWithoutAskingForTracking() async {
        isOnline = false
        await start(.salesAnalytics)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
        XCTAssertTrue(viewModel.isPresented)
        XCTAssertEqual(tracking.requestCount, 0)
        XCTAssertEqual(source.loads, [])
        viewModel.close()
        XCTAssertNil(viewModel.takeUnlocked(), "沒訂閱就關掉：回到原本的頁面")
    }

    // MARK: - 會員

    func testMembersAndUnknownStatusNeverTouchAds() async {
        for current in [MembershipStatus.unknown, .member(renewsAt: .distantFuture)] {
            status = current
            await start(.salesAnalytics)
            XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: false), "\(current)")
            viewModel.close()
        }
        XCTAssertEqual(tracking.requestCount, 0)
        XCTAssertEqual(source.loads, [])
    }

    func testJoiningFromThePromptStopsTheCountdownThenUnlocks() async {
        await start(.voidTransaction)
        viewModel.joinMembership()
        await clock.advance(seconds: 10)
        XCTAssertTrue(viewModel.isJoining)
        XCTAssertTrue(viewModel.isPresented)

        status = .member(renewsAt: .distantFuture)
        viewModel.membershipChanged()
        viewModel.closeMembership()
        XCTAssertFalse(viewModel.isJoining)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
        XCTAssertEqual(source.plays, [])
        XCTAssertTrue(passes.current.isEmpty, "會員不需要通行")
    }

    func testClosingThePaywallWithoutJoiningRestartsTheCountdown() async {
        for feature in [MembershipFeature.voidTransaction, .backfill, .exportReport] {
            await start(feature)
            await clock.advance(seconds: 3)
            viewModel.joinMembership()
            await clock.advance(seconds: 10)
            XCTAssertEqual(source.plays, [], "\(feature)")

            viewModel.closeMembership()
            await settle()
            XCTAssertFalse(viewModel.isJoining, "\(feature)")
            XCTAssertTrue(viewModel.isPresented, "\(feature)")
            XCTAssertEqual(viewModel.phase, .countdown(5), "\(feature)")
            viewModel.close()
            assertNothingHappened()
        }
    }

    func testAdPlaysOnceAfterComingBackFromThePaywall() async {
        await start(.backfill)
        viewModel.joinMembership()
        viewModel.closeMembership()
        await settle()
        await clock.advance(seconds: 5)
        XCTAssertEqual(source.plays.count, 1)
        XCTAssertEqual(viewModel.takeUnlocked(), .backfill)
    }

    /// 載入中打開付費牆：原本的 10 秒不算，回來重新等
    func testPaywallOpenedWhileLoadingRestartsTheWait() async {
        source.isLoadStuck = true
        await start(.backfill)
        await clock.advance(seconds: 8)
        viewModel.joinMembership()
        await clock.advance(seconds: 10)
        XCTAssertTrue(viewModel.isJoining)

        viewModel.closeMembership()
        await settle()
        await clock.advance(seconds: 9)
        XCTAssertEqual(viewModel.phase, .loading)
        source.isLoadStuck = false
        await settle()
        XCTAssertEqual(viewModel.phase, .countdown(5))
    }

    func testComingBackOfflineExplainsWhyThereIsNoAd() async {
        await start(.backfill)
        viewModel.joinMembership()
        isOnline = false
        viewModel.closeMembership()
        await settle()
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: true))
        viewModel.close()
        XCTAssertFalse(viewModel.isPresented)
        assertNothingHappened()
    }

    func testBecomingMemberDuringTheCountdownSkipsTheAd() async {
        await start(.voidTransaction)
        status = .member(renewsAt: .distantFuture)
        viewModel.membershipChanged()
        await clock.advance(seconds: 10)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(source.plays, [])
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
    }

    func testBecomingMemberDuringTheAdUnlocksEvenWhenItWasClosedEarly() async {
        source.isPlayStuck = true
        source.playResult = .notFinished
        await start(.voidTransaction)
        await clock.advance(seconds: 5)
        status = .member(renewsAt: .distantFuture)
        viewModel.membershipChanged()
        source.isPlayStuck = false
        await settle()
        XCTAssertEqual(viewModel.takeUnlocked(), .voidTransaction)
        XCTAssertTrue(passes.current.isEmpty)
    }

    // MARK: - 計時型：鎖定頁按按鈕

    func testLockedPagePlaysWithoutPromptOrCountdown() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        XCTAssertTrue(viewModel.isBusy(.salesAnalytics))
        XCTAssertFalse(viewModel.isBusy(.productPerformance))
        XCTAssertFalse(viewModel.isPresented)

        source.isLoadStuck = false
        await settle()
        XCTAssertEqual(source.plays, [.rewarded])
        XCTAssertEqual(passes.current, [.salesAnalytics])
        XCTAssertFalse(viewModel.isBusy(.salesAnalytics))
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertNil(viewModel.takeUnlocked(), "內容自己會出現，沒有要接著做的事")
    }

    func testLockedPageWaitsForTheAppToComeBackBeforePlaying() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        viewModel.setActive(false)
        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 20)
        XCTAssertEqual(source.plays, [])
        viewModel.setActive(true)
        await clock.advance(seconds: 1)
        XCTAssertEqual(source.plays, [.rewarded])
    }

    func testLeavingTheLockedPageWhileLoadingStopsTheAd() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        viewModel.cancelWaiting()
        XCTAssertFalse(viewModel.isBusy(.salesAnalytics))
        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 15)
        assertNothingHappened()
        XCTAssertFalse(viewModel.isPresented)
    }

    /// 滿版廣告蓋上去時，底下的畫面也會收到離開：播放中不能取消，看完仍要給通行
    func testLeavingThePageWhileTheAdPlaysKeepsTheReward() async {
        source.isPlayStuck = true
        await start(.salesAnalytics)
        viewModel.cancelWaiting()
        viewModel.close()
        source.isPlayStuck = false
        await settle()
        XCTAssertEqual(passes.current, [.salesAnalytics])
    }

    /// 分析頁的鎖定頁等廣告時，又按了工作區右上角的匯出：只有後按的繼續
    func testStartingAnotherPromptStopsTheWaitingOne() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        let export = makeViewModel()
        export.start(.exportReport)
        XCTAssertFalse(viewModel.isBusy(.salesAnalytics))
        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 5)
        XCTAssertEqual(source.plays, [.rewardedInterstitial])
        XCTAssertEqual(passes.current, [.exportReport])
    }

    func testOpeningAnotherPaywallStopsTheWaitingAd() async {
        source.isLoadStuck = true
        await start(.salesAnalytics)
        let export = makeViewModel()
        export.start(.exportReport, isUsable: false)
        source.isLoadStuck = false
        await settle()
        await clock.advance(seconds: 15)
        XCTAssertEqual(source.plays, [])
        XCTAssertTrue(export.isPresented)
        XCTAssertFalse(viewModel.isPresented)
    }

    func testJoinFromTheLockedPageOpensThePlainPaywall() async {
        viewModel.showPaywall(.salesAnalytics)
        XCTAssertEqual(viewModel.feature, .salesAnalytics)
        XCTAssertEqual(viewModel.phase, .paywall(showsAdHint: false))
        XCTAssertTrue(viewModel.isPresented)
        XCTAssertEqual(tracking.requestCount, 0)
    }
}
