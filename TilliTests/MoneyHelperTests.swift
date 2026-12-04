//
//  MoneyHelperTests.swift
//  TilliTests
//
//  MoneyHelper 的捨入與圖表用轉換。
//

import XCTest
@testable import Tilli

final class MoneyHelperTests: XCTestCase {

    /// 不指定捨入方式時，和幣別金額一樣用一般四捨五入（.5 一律進位，不是銀行家捨入）
    func testRoundUsesCurrencyRule() {
        let tie = Decimal(string: "0.125")!
        XCTAssertEqual(MoneyHelper.round(tie), Decimal(string: "0.13")!)
        XCTAssertEqual(MoneyHelper.round(tie), MoneyHelper.rounded(tie, currency: .usd))
        XCTAssertEqual(MoneyHelper.round(Decimal(string: "2.345")!), Decimal(string: "2.35")!)
    }

    func testRoundKeepsExplicitBankersMode() {
        XCTAssertEqual(MoneyHelper.round(Decimal(string: "0.125")!, roundingMode: .bankers), Decimal(string: "0.12")!)
    }

    func testToChartDoubleKeepsValue() {
        XCTAssertEqual(MoneyHelper.toChartDouble(Decimal(string: "1234.5")!), 1234.5)
        XCTAssertEqual(MoneyHelper.toChartDouble(0), 0)
    }

    func testCashTotalRoundsToCurrencyUnit() {
        XCTAssertEqual(MoneyHelper.rounded(Decimal(string: "99.5")!, currency: .twd), 100)
        XCTAssertEqual(MoneyHelper.rounded(Decimal(string: "10.005")!, currency: .usd), Decimal(string: "10.01")!)
    }
}
