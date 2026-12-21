//
//  MembershipStoreTests.swift
//  TilliTests
//
//  會員狀態的持有者：讀狀態的兩段順序、記住的到期日、購買與恢復、Debug 覆蓋。
//  App Store 用 `FakeSubscriptionSource` 代替；真正的購買流程用 `StoreKit/Tilli.storekit` 手動測。
//

import XCTest
@testable import Tilli

@MainActor
final class MembershipStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "MembershipStoreTests"
    private var source: FakeSubscriptionSource!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var nextMonth: Date { now.addingTimeInterval(30 * 86_400) }

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
        source = FakeSubscriptionSource()
    }

    private func makeStore(status: MembershipStatus = .unknown) -> MembershipStore {
        MembershipStore(status: status, source: source, defaults: defaults, now: { self.now })
    }

    /// 等背景工作（續訂細節、變動監聽）跑到指定結果，最多 2 秒
    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) async {
        for _ in 0..<100 where !condition() { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition(), line: line)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    // MARK: - 權限與 Debug 覆蓋

    func testStartsUnknownAndRefusesMemberFeatures() {
        let store = makeStore()
        XCTAssertEqual(store.status, .unknown)
        XCTAssertFalse(store.access(passes: AdPassStore()).isAllowed(.salesAnalytics))
    }

    func testAccessReadsCurrentStatusNotInitial() {
        let store = makeStore(status: .none)
        let passes = AdPassStore()
        let access = store.access(passes: passes)
        XCTAssertFalse(access.isAllowed(.salesAnalytics))
        store.debugOverride = .member
        XCTAssertTrue(access.isAllowed(.salesAnalytics))
    }

    func testDebugOverrideWinsOverRealStatus() {
        let store = makeStore(status: .member(renewsAt: .distantFuture))
        store.debugOverride = .expired
        XCTAssertEqual(store.status, .expired)
    }

    func testClearingDebugOverrideRestoresRealStatus() {
        let store = makeStore(status: .member(renewsAt: .distantFuture))
        store.debugOverride = .expired
        store.debugOverride = nil
        XCTAssertEqual(store.status, .member(renewsAt: .distantFuture))
    }

    func testDebugOverrideIsPersisted() {
        makeStore(status: .none).debugOverride = .trial
        let reopened = makeStore(status: .none)
        XCTAssertEqual(reopened.debugOverride, .trial)
        XCTAssertTrue(reopened.status.isEntitled)
    }

    func testDebugOptionsCoverEveryStatus() {
        let entitled = DebugMembershipStatus.allCases.filter { $0.status(now: Date()).isEntitled }
        XCTAssertEqual(DebugMembershipStatus.allCases.count, 7)
        XCTAssertEqual(entitled, [.trial, .member, .confirmingRenewal, .cancelledActive, .gracePeriod])
    }

    // MARK: - 讀狀態

    func testActiveSubscriptionIsMember() async {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: nextMonth))
        let store = makeStore()
        await store.refreshStatus()
        XCTAssertEqual(store.status, .member(renewsAt: nextMonth))
    }

    func testNeverSubscribedIsNone() async {
        let store = makeStore()
        await store.refreshStatus()
        XCTAssertEqual(store.status, .none)
    }

    func testStuckDetailDoesNotBlockTheMember() async {
        source.active = .mock(until: nextMonth)
        source.isDetailStuck = true
        let store = makeStore()
        await store.refreshStatus()
        XCTAssertTrue(store.access(passes: AdPassStore()).isAllowed(.voidTransaction))
    }

    func testDetailAddsCancelledState() async {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: nextMonth, willAutoRenew: false))
        let store = makeStore()
        await store.refreshStatus()
        await waitUntil { store.status == .cancelledActive(until: self.nextMonth) }
    }

    func testPastSubscriberIsExpiredNotNone() async {
        source.detail = .found(.mock(until: now.addingTimeInterval(-86_400), phase: .expired))
        let store = makeStore()
        await store.refreshStatus()
        await waitUntil { store.status == .expired }
    }

    func testDetailSayingExpiredDoesNotOverrideActiveSubscription() async {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: now.addingTimeInterval(-86_400), phase: .expired))
        source.canUseIntroOffer = true
        let store = makeStore()
        await store.refreshStatus()
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(store.status, .member(renewsAt: nextMonth))
        XCTAssertFalse(store.isIntroOfferEligible)
    }

    // MARK: - 記住會員有效到哪天

    func testReopenedAppIsMemberBeforeReadingAppStore() async {
        source.active = .mock(until: nextMonth)
        await makeStore().refreshStatus()
        XCTAssertEqual(makeStore().status, .member(renewsAt: nextMonth))
    }

    func testUnreadableSubscriptionStaysMemberUntilRememberedDate() async {
        source.active = .mock(until: nextMonth)
        await makeStore().refreshStatus()

        source.active = nil
        source.detail = .unavailable
        let reopened = makeStore()
        await reopened.refreshStatus()
        XCTAssertTrue(reopened.access(passes: AdPassStore()).isAllowed(.exportReport))

        now = nextMonth.addingTimeInterval(86_400)
        await reopened.refreshStatus()
        XCTAssertEqual(reopened.status, .expired)
        XCTAssertEqual(makeStore().status, .unknown, "記住的日期與緩衝都已過，開 App 時不先放行")
    }

    func testReopenedAppRemembersTrial() async {
        source.active = .mock(until: nextMonth, isInTrial: true)
        source.detail = .unavailable
        await makeStore().refreshStatus()
        XCTAssertEqual(makeStore().status, .trial(until: nextMonth))
    }

    func testSwitchingToAppleIDWithoutSubscriptionEndsMembership() async {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: nextMonth))
        let store = makeStore()
        await store.refreshStatus()

        source.active = nil
        source.detail = .neverSubscribed
        await store.refreshStatus()
        await waitUntil { store.status == .none }
        XCTAssertEqual(makeStore().status, .unknown, "下次開 App 也不再相信前一個帳號的日期")
    }

    // MARK: - 續訂日讀不到續訂：緩衝一天

    /// 到期日已到、App Store 還沒有續訂紀錄
    private func makeStoreAtRenewalDate(isInTrial: Bool = false, detail: SubscriptionLookup) async -> MembershipStore {
        source.active = .mock(until: nextMonth, isInTrial: isInTrial)
        source.detail = .unavailable
        let store = makeStore()
        await store.refreshStatus()
        now = nextMonth
        source.active = nil
        source.detail = detail
        await store.refreshStatus()
        return store
    }

    func testRenewalDayWithoutNetworkKeepsMemberForOneDay() async {
        for isInTrial in [false, true] {
            now = Date(timeIntervalSince1970: 1_800_000_000)
            defaults.removePersistentDomain(forName: suite)
            let store = await makeStoreAtRenewalDate(isInTrial: isInTrial, detail: .unavailable)
            let bufferEnd = now.addingTimeInterval(86_400)
            XCTAssertEqual(store.status, .confirmingRenewal(until: bufferEnd))
            XCTAssertTrue(store.access(passes: AdPassStore()).isAllowed(.voidTransaction))
            XCTAssertEqual(makeStore().status, .confirmingRenewal(until: bufferEnd), "重開 App 也一樣")

            now = bufferEnd
            await store.refreshStatus()
            XCTAssertEqual(store.status, .expired)
        }
    }

    func testRenewalArrivingDuringBufferMakesMemberAgain() async {
        let store = await makeStoreAtRenewalDate(detail: .unavailable)
        let later = now.addingTimeInterval(30 * 86_400)
        source.active = .mock(until: later)
        await store.refreshStatus()
        XCTAssertEqual(store.status, .member(renewsAt: later))
    }

    func testKnownCancellationHasNoBuffer() async {
        let store = await makeCancelledStore()
        now = nextMonth
        source.active = nil
        source.detail = .unavailable
        await store.refreshStatus()
        XCTAssertEqual(store.status, .expired)
    }

    func testCancellationLearnedAfterExpiryEndsBuffer() async {
        let store = await makeStoreAtRenewalDate(
            detail: .found(.mock(until: nextMonth, willAutoRenew: false, phase: .expired)))
        await waitUntil { store.status == .expired }
        XCTAssertEqual(makeStore().status, .unknown)
    }

    func testRefundHasNoBuffer() async {
        let store = await makeStoreAtRenewalDate(detail: .found(.mock(until: nextMonth, phase: .revoked)))
        await waitUntil { store.status == .expired }
        XCTAssertEqual(makeStore().status, .unknown)
    }

    func testRefundEndsMembershipBeforeRememberedDate() async {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: nextMonth))
        let store = makeStore()
        await store.refreshStatus()

        source.active = nil
        source.detail = .found(.mock(until: nextMonth, phase: .revoked))
        await store.refreshStatus()
        await waitUntil { store.status == .expired }

        source.detail = .unavailable
        let reopened = makeStore()
        await reopened.refreshStatus()
        XCTAssertEqual(reopened.status, .expired)
    }

    // MARK: - App 一直開著到期（用真正的時間）

    func testBufferEndingWhileOpenEndsMembership() async {
        defaults.set(Date().addingTimeInterval(0.3 - 86_400), forKey: "membershipValidUntil")
        source.detail = .unavailable
        let store = MembershipStore(source: source, defaults: defaults)
        await store.refreshStatus()
        XCTAssertTrue(store.status.isEntitled)
        await waitUntil { store.status == .expired }
    }

    func testGracePeriodEndingWhileOpenEndsMembershipWhenDetailIsUnavailable() async {
        let graceEnd = Date().addingTimeInterval(0.5)
        source.active = .mock(until: Date().addingTimeInterval(-60), phase: .inGracePeriod)
        source.detail = .found(.mock(until: graceEnd, phase: .inGracePeriod))
        let store = MembershipStore(source: source, defaults: defaults)
        await store.refreshStatus()
        await waitUntil { store.status == .gracePeriod(until: graceEnd) }

        source.detail = .unavailable
        await store.refreshStatus()
        XCTAssertTrue(store.status.isEntitled)
        source.active = nil
        await waitUntil { store.status == .expired }
    }

    // MARK: - 已取消續訂

    /// 已經知道取消了續訂的會員
    private func makeCancelledStore() async -> MembershipStore {
        source.active = .mock(until: nextMonth)
        source.detail = .found(.mock(until: nextMonth, willAutoRenew: false))
        let store = makeStore()
        await store.refreshStatus()
        await waitUntil { store.status == .cancelledActive(until: self.nextMonth) }
        return store
    }

    func testKnownCancellationSurvivesRefreshWithoutDetail() async {
        let store = await makeCancelledStore()
        source.detail = .unavailable
        await store.refreshStatus()
        XCTAssertEqual(store.status, .cancelledActive(until: nextMonth))
    }

    func testKnownCancellationSurvivesReopeningWithoutDetail() async {
        _ = await makeCancelledStore()
        source.detail = .unavailable
        let reopened = makeStore()
        XCTAssertEqual(reopened.status, .cancelledActive(until: nextMonth))
        await reopened.refreshStatus()
        XCTAssertEqual(reopened.status, .cancelledActive(until: nextMonth))
    }

    func testTurningRenewalBackOnClearsCancellation() async {
        let store = await makeCancelledStore()
        source.detail = .found(.mock(until: nextMonth))
        await store.refreshStatus()
        await waitUntil { store.status == .member(renewsAt: self.nextMonth) }
        XCTAssertEqual(makeStore().status, .member(renewsAt: nextMonth))
    }

    func testNewPeriodAfterCancellationIsMember() async {
        let store = await makeCancelledStore()
        let later = nextMonth.addingTimeInterval(30 * 86_400)
        source.active = .mock(until: later)
        source.detail = .unavailable
        await store.refreshStatus()
        XCTAssertEqual(store.status, .member(renewsAt: later))
    }

    // MARK: - App 開著時的變動

    func testRefundWhileOpenEndsMembership() async {
        source.active = .mock(until: nextMonth)
        source.detail = .unavailable
        let store = makeStore()
        await store.start()

        source.active = nil
        source.send(.mock(until: nextMonth, phase: .revoked))
        await waitUntil { store.status == .expired }
    }

    func testOldRefundDoesNotEndNewerSubscription() async {
        source.active = .mock(until: nextMonth)
        source.detail = .unavailable
        let store = makeStore()
        await store.start()

        source.active = nil
        source.send(.mock(until: now.addingTimeInterval(-86_400), phase: .revoked))
        try? await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(store.status.isEntitled)
    }

    func testRedeemedCodeMakesMemberEvenIfNotListedYet() async {
        let store = makeStore()
        await store.start()
        source.send(.mock(until: nextMonth))
        await waitUntil { store.status.isEntitled }
    }

    // MARK: - 方案、購買、恢復

    func testStartLoadsPlansAndIntroOffer() async {
        source.availablePlans = [.mockMonthly, .mockYearly]
        source.canUseIntroOffer = true
        let store = makeStore()
        await store.start()
        XCTAssertEqual(store.plans, [.mockMonthly, .mockYearly])
        await waitUntil { store.isIntroOfferEligible }
    }

    func testPlansAreRetriedWhenMissing() async {
        let store = makeStore()
        XCTAssertFalse(store.didFailToLoadPlans, "還沒讀過不算失敗")
        await store.start()
        XCTAssertTrue(store.plans.isEmpty)
        XCTAssertTrue(store.didFailToLoadPlans)
        source.availablePlans = [.mockMonthly]
        await store.loadPlansIfNeeded()
        XCTAssertFalse(store.didFailToLoadPlans)
        XCTAssertEqual(store.plans, [.mockMonthly])
    }

    func testPurchaseMakesMemberEvenIfNotListedYet() async {
        source.purchaseResponse = .success(.mock(until: nextMonth, isInTrial: true))
        source.detail = .unavailable
        let store = makeStore(status: .none)
        let result = await store.purchase(.mockYearly)
        XCTAssertEqual(result, .success)
        XCTAssertEqual(store.status, .trial(until: nextMonth))
    }

    func testUnfinishedPurchasesDoNotChangeStatus() async {
        let store = makeStore(status: .none)
        for (response, expected) in [(PurchaseResponse.cancelled, PurchaseResult.cancelled), (.pending, .pending), (.failed, .failed)] {
            source.purchaseResponse = response
            let result = await store.purchase(.mockMonthly)
            XCTAssertEqual(result, expected)
            XCTAssertEqual(store.status, .none)
        }
    }

    func testRestoreFindsSubscription() async {
        source.active = .mock(until: nextMonth)
        let store = makeStore(status: .none)
        let restored = await store.restore()
        XCTAssertTrue(restored)
        XCTAssertTrue(store.status.isEntitled)
    }

    func testRestoreWaitsForDetailBeforeReporting() async {
        source.detail = .found(.mock(until: nextMonth))
        source.isDetailStuck = true
        let store = makeStore(status: .none)
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            source.isDetailStuck = false
        }
        let restored = await store.restore()
        XCTAssertTrue(restored)
        XCTAssertTrue(store.status.isEntitled)
    }

    func testRestoreStopsWaitingForStuckDetail() async {
        source.isDetailStuck = true
        let start = Date()
        let restored = await makeStore(status: .none).restore()
        XCTAssertTrue(restored)
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
    }

    func testFailedRestoreReportsFailure() async {
        source.syncSucceeds = false
        let restored = await makeStore(status: .none).restore()
        XCTAssertFalse(restored)
    }
}
