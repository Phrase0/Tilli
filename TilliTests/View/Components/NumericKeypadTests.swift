//
//  NumericKeypadTests.swift
//  TilliTests
//
//  共用數字鍵盤最下面一排：左邊那格依用途放小數點、± 或不放（0 佔兩格）。
//

import XCTest
@testable import Tilli

final class NumericKeypadTests: XCTestCase {

    func testWithoutLeadingKeyZeroSpansTwoColumns() {
        XCTAssertEqual(NumericKeypad.lastRow(for: .none), [
            .init(key: .digit("0"), columns: 2, isEnabled: true),
            .init(key: .delete, columns: 1, isEnabled: true),
        ])
    }

    func testDecimalPointSitsLeftOfZero() {
        XCTAssertEqual(NumericKeypad.lastRow(for: .decimalPoint), [
            .init(key: .decimalPoint, columns: 1, isEnabled: true),
            .init(key: .digit("0"), columns: 1, isEnabled: true),
            .init(key: .delete, columns: 1, isEnabled: true),
        ])
    }

    func testToggleSignSitsLeftOfZeroAndCanBeDisabled() {
        XCTAssertEqual(NumericKeypad.lastRow(for: .toggleSign(isEnabled: false)), [
            .init(key: .toggleSign, columns: 1, isEnabled: false),
            .init(key: .digit("0"), columns: 1, isEnabled: true),
            .init(key: .delete, columns: 1, isEnabled: true),
        ])
    }
}
