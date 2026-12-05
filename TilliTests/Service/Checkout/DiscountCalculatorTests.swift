//
//  DiscountCalculatorTests.swift
//  TilliTests
//
//  Created by Peiyun on 2026/9/13.
//
//  折扣計算：金額、順序（先百分比後定額）、clamp、快照。
//

import XCTest
@testable import Tilli

final class DiscountCalculatorTests: XCTestCase {

    // MARK: - 總額取整：客人付的數字就是帳上的數字

    func testPercentageTotalIsRoundedToTheCurrencyUnit() {
        // 55 打九折 = 49.5，客人付 50（四捨五入），折扣記 5，不是 5.5
        XCTAssertEqual(DiscountCalculator.total(subtotal: 55, discounts: [.percentage(10)], currency: .twd), 50)
        let applied = DiscountCalculator.applied(for: [.percentage(10)], subtotal: 55, currency: .twd)
        XCTAssertEqual(applied.map(\.amount), [5])
    }

    func testRoundedTotalAndAppliedAmountsStayConsistent() {
        // 總額 = 小計 − Σ 折扣快照，百分比取整後再扣定額
        let discounts: [DiscountModel] = [.percentage(10), .amount(20)]
        let total = DiscountCalculator.total(subtotal: 155, discounts: discounts, currency: .twd)
        let applied = DiscountCalculator.applied(for: discounts, subtotal: 155, currency: .twd)

        // 155 → 九折 139.5 → 140 → −20 = 120
        XCTAssertEqual(total, 120)
        XCTAssertEqual(applied.map(\.amount), [15, 20])
        XCTAssertEqual(MoneyHelper.subtract(155, MoneyHelper.sum(applied.map(\.amount))), total)
    }

    func testTwoDecimalCurrencyRoundsToTheCent() {
        // 4.25 打九折 = 3.825 → 3.83
        XCTAssertEqual(DiscountCalculator.total(subtotal: Decimal(string: "4.25")!, discounts: [.percentage(10)], currency: .usd), Decimal(string: "3.83")!)
        let applied = DiscountCalculator.applied(for: [.percentage(10)], subtotal: Decimal(string: "4.25")!, currency: .usd)
        XCTAssertEqual(applied.map(\.amount), [Decimal(string: "0.42")!])
    }

    // MARK: - 單一折扣金額

    func testPercentageAmount() {
        // 200 的 10%（打九折）= 20
        XCTAssertEqual(
            DiscountCalculator.applied(for: [DiscountModel(type: .percentage, value: 10)], subtotal: 200, currency: .twd).first?.amount ?? 0,
            20
        )
    }

    func testFixedAmount() {
        XCTAssertEqual(
            DiscountCalculator.applied(for: [DiscountModel(type: .amount, value: 20)], subtotal: 200, currency: .twd).first?.amount ?? 0,
            20
        )
    }

    // MARK: - 計算順序：先百分比、後定額

    func testPercentageAppliedBeforeFixedAmount() {
        let total = DiscountCalculator.total(
            subtotal: 200,
            discounts: [.percentage(10), .amount(20)], currency: .twd)

        // 200 → 九折 180 → −20 = 160
        // 若順序寫反（先 −20 再九折）會得到 162，這條就是用來擋那個 bug
        XCTAssertEqual(total, 160)
    }

    func testDiscountOrderIsIndependentOfArrayOrder() {
        let a = DiscountCalculator.total(subtotal: 200, discounts: [.percentage(10), .amount(20)], currency: .twd)
        let b = DiscountCalculator.total(subtotal: 200, discounts: [.amount(20), .percentage(10)], currency: .twd)

        XCTAssertEqual(a, b, "順序由型別決定，不該受陣列排列影響")
        XCTAssertEqual(a, 160)
    }

    func testCombinedAmountEqualsSubtotalMinusTotal() {
        let discounts: [DiscountModel] = [.percentage(10), .amount(20)]
        let amount = MoneyHelper.subtract(200, DiscountCalculator.total(subtotal: 200, discounts: discounts, currency: .twd))

        XCTAssertEqual(amount, 40)
        XCTAssertEqual(
            DiscountCalculator.total(subtotal: 200, discounts: discounts, currency: .twd),
            200 - amount
        )
    }

    // MARK: - Clamp 上界（報表不可出現負營收）

    func testFixedAmountIsClampedToSubtotal() {
        // 小計 50、折抵 100 → 只能折 50
        XCTAssertEqual(
            DiscountCalculator.applied(for: [DiscountModel(type: .amount, value: 100)], subtotal: 50, currency: .twd).first?.amount ?? 0,
            50
        )
        XCTAssertEqual(
            DiscountCalculator.total(subtotal: 50, discounts: [.amount(100)], currency: .twd),
            0,
            "總額不可為負"
        )
    }

    func testPercentageOverHundredIsClampedToHundred() {
        XCTAssertEqual(
            DiscountCalculator.applied(for: [DiscountModel(type: .percentage, value: 150)], subtotal: 200, currency: .twd).first?.amount ?? 0,
            200
        )
        XCTAssertEqual(
            DiscountCalculator.total(subtotal: 200, discounts: [.percentage(150)], currency: .twd),
            0
        )
    }

    // MARK: - Clamp 下界

    func testNegativeDiscountValueIsClampedToZero() {
        XCTAssertEqual(DiscountCalculator.applied(for: [DiscountModel(type: .amount, value: -50)], subtotal: 200, currency: .twd).first?.amount ?? 0, 0)
        XCTAssertEqual(DiscountCalculator.applied(for: [DiscountModel(type: .percentage, value: -10)], subtotal: 200, currency: .twd).first?.amount ?? 0, 0)
        XCTAssertEqual(DiscountCalculator.total(subtotal: 200, discounts: [.amount(-50)], currency: .twd), 200)
    }

    // MARK: - 邊界

    func testZeroSubtotalNeverDividesByZero() {
        XCTAssertEqual(DiscountCalculator.applied(for: [DiscountModel(type: .percentage, value: 10)], subtotal: 0, currency: .twd).first?.amount ?? 0, 0)
        XCTAssertEqual(DiscountCalculator.applied(for: [DiscountModel(type: .amount, value: 10)], subtotal: 0, currency: .twd).first?.amount ?? 0, 0)
        XCTAssertEqual(MoneyHelper.subtract(0, DiscountCalculator.total(subtotal: 0, discounts: [.percentage(10)], currency: .twd)), 0)
        XCTAssertEqual(DiscountCalculator.total(subtotal: 0, discounts: [.amount(10)], currency: .twd), 0)
    }

    func testEmptyDiscountsLeaveSubtotalUnchanged() {
        XCTAssertEqual(MoneyHelper.subtract(200, DiscountCalculator.total(subtotal: 200, discounts: [], currency: .twd)), 0)
        XCTAssertEqual(DiscountCalculator.total(subtotal: 200, discounts: [], currency: .twd), 200)
        XCTAssertEqual(DiscountCalculator.total(subtotal: 200, discount: nil, currency: .twd), 200)
    }

    func testTwoPercentageDiscountsApplySequentially() {
        // UI 不允許同時選兩個百分比，但資料層要可預測、不能爆
        // 200 → 九折 180 → 再九折 162
        XCTAssertEqual(
            DiscountCalculator.total(subtotal: 200, discounts: [.percentage(10), .percentage(10)], currency: .twd),
            162
        )
    }

    // MARK: - effective：寫進流水帳前的收斂

    func testEffectiveClampsFixedAmountButKeepsIdentity() {
        let id = UUID()
        let original = DiscountModel.amount(100, id: id)

        let effective = DiscountCalculator.effective(original, subtotal: 50)

        XCTAssertEqual(effective?.value, 50, "超過小計的部分被 clamp 掉")
        XCTAssertEqual(effective?.id, id, "id 必須保留，否則對不回 event.discounts 的設定")
        XCTAssertEqual(effective?.type, .amount)
    }

    func testEffectiveReturnsUnchangedWhenWithinLimit() {
        let original = DiscountModel.amount(20)
        XCTAssertEqual(DiscountCalculator.effective(original, subtotal: 200), original)

        let percentage = DiscountModel.percentage(10)
        XCTAssertEqual(DiscountCalculator.effective(percentage, subtotal: 200), percentage)
    }

    func testEffectiveClampsPercentageOverHundred() {
        let effective = DiscountCalculator.effective(.percentage(150), subtotal: 200)
        XCTAssertEqual(effective?.value, 100)
    }

    func testEffectiveOfNilIsNil() {
        XCTAssertNil(DiscountCalculator.effective(nil, subtotal: 200))
    }

    /// ⭐ 即使呼叫端傳進未 clamp 的折扣，寫進流水帳的金額仍然不會讓營收變負。
    func testUnclampedDiscountCannotProduceNegativeRevenue() {
        let subtotal: Decimal = 50
        let effective = DiscountCalculator.effective(.amount(9999), subtotal: subtotal)
        let total = DiscountCalculator.total(subtotal: subtotal, discount: effective, currency: .twd)

        XCTAssertEqual(total, 0)
        XCTAssertGreaterThanOrEqual(total, 0)
    }

    // MARK: - exceedsSubtotal（UI 提示用）

    func testExceedsSubtotal() {
        XCTAssertTrue(DiscountCalculator.exceedsSubtotal(.amount(100), subtotal: 50))
        XCTAssertFalse(DiscountCalculator.exceedsSubtotal(.amount(50), subtotal: 50))
        XCTAssertFalse(DiscountCalculator.exceedsSubtotal(.amount(10), subtotal: 50))

        // 百分比只有 > 100 才算超過
        XCTAssertFalse(DiscountCalculator.exceedsSubtotal(.percentage(100), subtotal: 50))
        XCTAssertTrue(DiscountCalculator.exceedsSubtotal(.percentage(101), subtotal: 50))

        // 沒折扣或小計為 0 → 不算超過
        XCTAssertFalse(DiscountCalculator.exceedsSubtotal(nil, subtotal: 50))
        XCTAssertFalse(DiscountCalculator.exceedsSubtotal(.amount(100), subtotal: 0))
    }

    // MARK: - 流水帳

    func testAmountForTransactionSumsAppliedSnapshots() {
        let transaction = TransactionModel.mock(
            items: [.mock(price: 100, quantity: 2)],   // 小計 200
            appliedDiscounts: [
                .mock(type: .percentage, value: 10, amount: 20),
                .mock(type: .amount, value: 15, amount: 15)
            ]
        )

        XCTAssertEqual(transaction.subtotal, 200)
        XCTAssertEqual(DiscountCalculator.amount(for: transaction), 35)
    }

    /// ⭐ 折抵金額是**快照**，不從設定重算。
    /// 之後改了場次的折扣設定，歷史交易的金額必須原封不動。
    func testAmountForTransactionDoesNotRecomputeFromValue() {
        let transaction = TransactionModel.mock(
            items: [.mock(price: 100, quantity: 2)],   // 小計 200
            // value 與 amount 刻意不一致：模擬「當時只折得到 30」的情況
            appliedDiscounts: [.mock(type: .percentage, value: 50, amount: 30)]
        )

        // 若重算會得到 100（200 的 50%），但快照說 30
        XCTAssertEqual(DiscountCalculator.amount(for: transaction), 30)
    }

    func testAmountForTransactionWithoutDiscountIsZero() {
        let transaction = TransactionModel.mock(items: [.mock(price: 100, quantity: 2)])
        XCTAssertEqual(DiscountCalculator.amount(for: transaction), 0)
    }

    func testSanitizedClampsOversizedSnapshotAtWriteBoundary() {
        // 呼叫端給了超過小計的 amount（例如未來的匯入功能）
        let dirty: [AppliedDiscount] = [.mock(type: .amount, value: 999, amount: 999)]

        let clean = DiscountCalculator.sanitized(dirty, subtotal: 10)

        XCTAssertEqual(clean.first?.amount, 10, "折抵不可超過小計")
        XCTAssertEqual(clean.first?.value, 999, "設定值是快照，不該被動到")
    }

    // MARK: - 顯示文字

    func testDeductionText() {
        XCTAssertEqual(DiscountCalculator.deductionText(type: .percentage, value: 5), "5%")
        XCTAssertEqual(DiscountCalculator.deductionText(type: .amount, value: 5), "-5")
    }

    func testDeductionTextForTransaction() {
        let withDiscount = TransactionModel.mock(
            appliedDiscounts: [.mock(type: .amount, value: 5, amount: 5)]
        )
        XCTAssertEqual(DiscountCalculator.deductionText(for: withDiscount), "-5")

        let withoutDiscount = TransactionModel.mock()
        XCTAssertNil(DiscountCalculator.deductionText(for: withoutDiscount))
    }

    func testDisplayTextUsesCurrencySymbol() {
        XCTAssertEqual(DiscountCalculator.displayText(type: .percentage, value: 5), "5%")
        XCTAssertEqual(DiscountCalculator.displayText(type: .amount, value: 5, currency: "TWD"), "NT$5")
        XCTAssertEqual(DiscountCalculator.displayText(type: .amount, value: 5, currency: "JPY"), "¥5")
        XCTAssertEqual(DiscountCalculator.displayText(type: .amount, value: 5, currency: "USD"), "$5")
    }

    func testDiscountModelDisplayTextDelegatesToCalculator() {
        // DiscountModel.displayText 委派給 DiscountCalculator，兩者必須一致
        let discount = DiscountModel.amount(5)
        XCTAssertEqual(
            discount.displayText(currency: "TWD"),
            DiscountCalculator.displayText(type: .amount, value: 5, currency: "TWD")
        )
    }
}
