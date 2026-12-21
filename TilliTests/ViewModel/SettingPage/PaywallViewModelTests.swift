//
//  PaywallViewModelTests.swift
//  TilliTests
//
//  付費牆：預設年訂閱、省多少 %、試用與訂閱的文字、讀不到價格、購買與恢復的提示。
//

import XCTest
@testable import Tilli

@MainActor
final class PaywallViewModelTests: XCTestCase {

    private func make(_ plans: [PaywallPlan] = [.mockMonthly, .mockYearly], trial: Bool = true) -> PaywallViewModel {
        PaywallViewModel(plans: plans, isIntroOfferEligible: trial)
    }

    func testDefaultsToYearly() {
        XCTAssertEqual(make().selectedPeriod, .year)
        XCTAssertEqual(make().selectedPlan, .mockYearly)
    }

    func testSavingsPercentFor90And790Is27() {
        XCTAssertEqual(make().savingsPercent, 27)
    }

    func testSavingsNilWhenMissingAPlan() {
        XCTAssertNil(make([.mockMonthly]).savingsPercent)
        XCTAssertNil(make([.mockYearly]).savingsPercent)
    }

    func testSavingsNilWhenYearlyIsNotCheaper() {
        let yearly = PaywallPlan(id: "y", period: .year, displayPrice: "$1080", price: 1080, priceFormat: PaywallPlan.mockYearly.priceFormat)
        XCTAssertNil(make([.mockMonthly, yearly]).savingsPercent)
    }

    func testButtonTitleUsesTrialWhenEligible() {
        XCTAssertEqual(make(trial: true).primaryButtonTitleKey, "paywallStartTrial")
    }

    func testButtonTitleUsesSubscribeWhenNotEligible() {
        XCTAssertEqual(make(trial: false).primaryButtonTitleKey, "paywallSubscribe")
    }

    func testPriceFootnoteFollowsPeriodAndTrial() {
        let keys = [(PaywallPlan.Period.month, true), (.month, false), (.year, true), (.year, false)].map { period, trial in
            let viewModel = make(trial: trial)
            viewModel.selectedPeriod = period
            return viewModel.priceFootnoteKey
        }
        XCTAssertEqual(keys, ["paywallTrialThenMonthly", "paywallMonthly", "paywallTrialThenYearly", "paywallYearly"])
    }

    func testCanPurchaseNeedsAPlanAKnownStatusAndNothingInProgress() {
        let viewModel = make()
        XCTAssertTrue(viewModel.canPurchase(status: .none))
        XCTAssertFalse(viewModel.canPurchase(status: .unknown))
        XCTAssertFalse(make([]).canPurchase(status: .none))
        viewModel.isWorking = true
        XCTAssertFalse(viewModel.canPurchase(status: .none))
    }

    func testEmptyPlansHasNothingSelected() {
        XCTAssertNil(make([]).selectedPlan)
    }

    func testMonthlyEquivalentOnlyForYearlyPlan() {
        XCTAssertEqual(PaywallPlan.mockYearly.monthlyEquivalent, "$66")
        XCTAssertNil(PaywallPlan.mockMonthly.monthlyEquivalent)
    }

    func testMonthlyEquivalentKeepsCentsWhenTheCurrencyHasThem() {
        let yearly = PaywallPlan(id: "y", period: .year, displayPrice: "$30.00", price: 30,
                                 priceFormat: .currency(code: "USD").locale(Locale(identifier: "en_US")))
        XCTAssertEqual(yearly.monthlyEquivalent, "$2.50")
    }

    func testPlansArrivingLaterAreUsed() {
        let viewModel = make([], trial: false)
        viewModel.update(plans: [.mockMonthly, .mockYearly], isIntroOfferEligible: true)
        XCTAssertEqual(viewModel.selectedPlan, .mockYearly)
        XCTAssertEqual(viewModel.primaryButtonTitleKey, "paywallStartTrial")
    }

    func testSelectsTheOnlyPlanWhenYearlyIsMissing() {
        XCTAssertEqual(make([.mockMonthly]).selectedPlan, .mockMonthly)
    }

    func testNoticeAfterPurchase() {
        let viewModel = make()
        for (result, notice) in [(PurchaseResult.pending, PaywallNotice.purchasePending), (.failed, .purchaseFailed)] {
            viewModel.notice = nil
            viewModel.finishPurchase(result)
            XCTAssertEqual(viewModel.notice, notice)
        }
        for result in [PurchaseResult.success, .cancelled] {
            viewModel.notice = nil
            viewModel.finishPurchase(result)
            XCTAssertNil(viewModel.notice)
        }
    }

    func testNoticeAfterRestore() {
        XCTAssertEqual(PaywallNotice.afterRestore(succeeded: false, isEntitled: false), .restoreFailed)
        XCTAssertEqual(PaywallNotice.afterRestore(succeeded: true, isEntitled: false), .nothingToRestore)
        XCTAssertEqual(PaywallNotice.afterRestore(succeeded: true, isEntitled: true), .restored)
    }
}
