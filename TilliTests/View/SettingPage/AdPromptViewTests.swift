//
//  AdPromptViewTests.swift
//  TilliTests
//
//  提示頁與鎖定頁：按鈕讀得到、按了有作用，等廣告時不能重複按；看廣告的文字中英文都有。
//

import XCTest
import SwiftUI
@testable import Tilli

@MainActor
final class AdPromptViewTests: XCTestCase {

    private let source = FakeRewardedAdSource()
    private let passes = AdPassStore()

    private func makeViewModel() -> AdPromptViewModel {
        let viewModel = AdPromptViewModel()
        viewModel.updateDataManagers(
            player: RewardedAdPlayer(source: source, tracking: FakeTrackingPermission(), isOnline: { true }),
            passes: passes,
            status: { .none }
        )
        return viewModel
    }

    private func show(_ viewModel: AdPromptViewModel) -> InteractionHarness<some View> {
        InteractionHarness(AdPromptView(viewModel: viewModel)
            .environmentObject(MembershipStore(status: .none, source: FakeSubscriptionSource())))
    }

    private func labels(_ harness: InteractionHarness<some View>) -> [String] {
        harness.elements.compactMap(\.accessibilityLabel)
    }

    override func tearDown() async throws {
        source.isLoadStuck = false
        source.isPlayStuck = false
        try await super.tearDown()
    }

    func testPromptOffersThreeChoicesAndReadsTheCountdown() {
        let viewModel = makeViewModel()
        viewModel.start(.voidTransaction)
        let harness = show(viewModel)
        let labels = labels(harness)
        for key in ["adOfferOnce", "adWatch", "adSkipWithMembership", "adBack"] {
            let text = String.localized(String.LocalizationValue(key))
            XCTAssertTrue(labels.contains(text), "\(text) 不在 \(labels)")
        }
        guard case .countdown(let seconds) = viewModel.phase else { return XCTFail("\(viewModel.phase)") }
        XCTAssertTrue(labels.contains(String.localized("adCountdownAccessibility \(seconds)")), "\(labels)")
    }

    func testBackStopsTheCountdown() {
        let viewModel = makeViewModel()
        viewModel.start(.voidTransaction)
        let harness = show(viewModel)
        XCTAssertTrue(harness.tap(String.localized("adBack")))
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertEqual(viewModel.phase, .idle)
        XCTAssertEqual(source.plays, [])
    }

    func testWatchPlaysTheAd() {
        source.isPlayStuck = true
        let watching = makeViewModel()
        watching.start(.voidTransaction)
        XCTAssertTrue(show(watching).tap(String.localized("adWatch")))
        XCTAssertEqual(watching.phase, .playing)
    }

    // MARK: - 疊在提示頁上的付費牆

    /// 像正式的入口一樣打開提示頁；能用之後接著開下一個視窗
    private struct Entrance: View {
        @ObservedObject var viewModel: AdPromptViewModel
        @State private var isUnlocked = false

        var body: some View {
            Color.clear
                .sheet(isPresented: $isUnlocked) { Text(verbatim: "原本的動作") }
                .membershipPaywall(viewModel) { _ in isUnlocked = true }
        }
    }

    /// 打開提示頁，再按「成為會員，跳過廣告」
    private func showPaywallOverPrompt(_ viewModel: AdPromptViewModel, subscriptions: FakeSubscriptionSource) throws -> InteractionHarness<some View> {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: #function))
        defaults.removePersistentDomain(forName: #function)
        let harness = InteractionHarness(Entrance(viewModel: viewModel)
            .environmentObject(MembershipStore(status: .none, source: subscriptions, defaults: defaults))
            .environmentObject(passes)
            .environmentObject(RewardedAdPlayer(source: source, tracking: FakeTrackingPermission(), isOnline: { true })))
        viewModel.start(.voidTransaction)
        harness.settle(1)
        XCTAssertTrue(harness.tap(String.localized("adSkipWithMembership")))
        harness.settle(1)
        XCTAssertTrue(labels(harness).contains { $0.contains(String.localized("paywallReasonHint")) })
        return harness
    }

    func testClosingThePaywallGoesBackToThePrompt() throws {
        let viewModel = AdPromptViewModel()
        let harness = try showPaywallOverPrompt(viewModel, subscriptions: FakeSubscriptionSource())
        XCTAssertTrue(harness.tap(String.localized("commonClose")))
        harness.settle(1)
        let labels = labels(harness)
        XCTAssertTrue(viewModel.isPresented)
        XCTAssertTrue(labels.contains(String.localized("adWatch")), "\(labels)")
        XCTAssertFalse(labels.contains { $0.contains(String.localized("paywallReasonHint")) }, "\(labels)")
        XCTAssertEqual(source.plays, [])
    }

    func testJoiningFromThePaywallClosesBothAndContinues() throws {
        let subscriptions = FakeSubscriptionSource()
        let viewModel = AdPromptViewModel()
        let harness = try showPaywallOverPrompt(viewModel, subscriptions: subscriptions)
        subscriptions.active = .mock(until: Date().addingTimeInterval(86_400))
        XCTAssertTrue(harness.tap(String.localized("membershipRestore")))
        harness.settle(3)
        let labels = labels(harness)
        XCTAssertFalse(viewModel.isPresented)
        XCTAssertTrue(labels.contains("原本的動作"), "\(labels)")
        XCTAssertFalse(labels.contains(String.localized("adWatch")), "\(labels)")
        XCTAssertEqual(source.plays, [])
    }

    func testPaywallExplainsHowToWatchAnAdWhenOneIsNotAvailable() {
        source.canLoad = false
        let viewModel = makeViewModel()
        viewModel.start(.salesAnalytics)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let labels = labels(show(viewModel))
        XCTAssertTrue(labels.contains { $0.contains(String.localized("adOfflineTimed")) }, "\(labels)")
    }

    func testLockedPageButtonsAndLoadingState() {
        var watched = 0, joined = 0
        let idle = InteractionHarness(MembershipLockedView(feature: .salesAnalytics, isLoadingAd: false,
                                                           onWatchAd: { watched += 1 }, onJoin: { joined += 1 }))
        XCTAssertTrue(labels(idle).contains(String.localized("adOfferTimed")))
        XCTAssertTrue(idle.tap(String.localized("adWatch")))
        XCTAssertTrue(idle.tap(String.localized("membershipJoin")))
        XCTAssertEqual([watched, joined], [1, 1])

        let loading = InteractionHarness(MembershipLockedView(feature: .salesAnalytics, isLoadingAd: true,
                                                              onWatchAd: { watched += 1 }, onJoin: {}))
        let button = loading.elements.first { $0.accessibilityLabel == String.localized("adWatch") }
        XCTAssertEqual(button?.accessibilityTraits.contains([.button, .notEnabled]), true, "轉圈時仍讀得出按鈕名稱，而且不能按")
        loading.tap(String.localized("adWatch"))
        XCTAssertEqual(watched, 1, "載入中不能重複按")
    }

    func testEveryAdTextIsTranslated() throws {
        let keys = ["adOfferOnce", "adOfferTimed", "adStartingSoon", "adCountdownAccessibility %lld", "adLoading", "adWatch",
                    "adSkipWithMembership", "adBack", "adOfflineOnce", "adOfflineTimed", "adTimeLeft %@"]
        for language in ["zh-Hant", "en"] {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            for key in keys {
                XCTAssertNotEqual(bundle.localizedString(forKey: key, value: "缺", table: nil), "缺", "\(language) \(key)")
            }
        }
    }
}
