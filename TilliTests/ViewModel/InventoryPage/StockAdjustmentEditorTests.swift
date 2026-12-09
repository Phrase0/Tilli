//
//  StockAdjustmentEditorTests.swift
//  TilliTests
//
//  調整庫存面板：增減／盤點兩種模式、原因依正負可選、能不能存。
//

import XCTest
@testable import Tilli

final class StockAdjustmentEditorTests: XCTestCase {

    func testPlusEnablesInboundReasonsOnly() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.increment()
        XCTAssertTrue(editor.isReasonEnabled(.purchase))
        XCTAssertTrue(editor.isReasonEnabled(.returnIn))
        XCTAssertTrue(editor.isReasonEnabled(.adjustment))
        XCTAssertFalse(editor.isReasonEnabled(.inventoryLoss))
        XCTAssertFalse(editor.isReasonEnabled(.damaged))
    }

    func testMinusSwitchesDefaultReasonToInventoryLoss() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.increment()
        editor.selectReason(.returnIn)
        editor.decrement()
        editor.decrement()
        XCTAssertEqual(editor.stockDelta, -1)
        XCTAssertEqual(editor.reason, .inventoryLoss, "退貨入庫不能用在減少，換成減少的第一個")
    }

    func testDisabledReasonCannotBeSelected() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.increment()
        editor.selectReason(.damaged)
        XCTAssertEqual(editor.reason, .purchase)
    }

    func testZeroDeltaDisablesAllReasonsAndSave() {
        let editor = StockAdjustmentEditor(originalStock: 10)
        XCTAssertEqual(editor.stockDelta, 0)
        for reason in StockAdjustmentEditor.reasonOrder {
            XCTAssertFalse(editor.isReasonEnabled(reason))
        }
        XCTAssertFalse(editor.canSave)
        XCTAssertNil(editor.change(productId: UUID(), timestamp: Date()))
    }

    func testReasonOrderListsSevenManualReasons() {
        XCTAssertEqual(StockAdjustmentEditor.reasonOrder,
                       [.purchase, .returnIn, .inventoryLoss, .damaged, .expired, .internalUse, .adjustment])
    }

    func testAdjustmentReasonSurvivesDirectionChange() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.increment()
        editor.selectReason(.adjustment)
        editor.decrement()
        editor.decrement()
        XCTAssertEqual(editor.reason, .adjustment, "其他調整兩個方向都能選，不換")
    }

    func testAdjustmentNeedsNonBlankCustomReason() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.increment()
        editor.selectReason(.adjustment)
        editor.customReason = "  "
        XCTAssertFalse(editor.canSave)
        editor.customReason = "送樣品"
        XCTAssertTrue(editor.canSave)
    }

    func testDecrementStopsAtZero() {
        var editor = StockAdjustmentEditor(originalStock: 1)
        XCTAssertTrue(editor.canDecrement)
        editor.decrement()
        XCTAssertEqual(editor.newStock, 0)
        XCTAssertFalse(editor.canDecrement)
        editor.decrement()
        XCTAssertEqual(editor.newStock, 0, "按不下去時不變")
    }

    func testIncrementStopsAtNineDigits() {
        var editor = StockAdjustmentEditor(originalStock: 999_999_999)
        XCTAssertFalse(editor.canIncrement)
        editor.increment()
        XCTAssertEqual(editor.stockDelta, 0)
    }

    func testOversoldNeedsZeroOrMoreToSave() {
        var editor = StockAdjustmentEditor(originalStock: -2)
        XCTAssertTrue(editor.isOversold)
        XCTAssertFalse(editor.canDecrement)
        editor.increment()
        XCTAssertFalse(editor.canSave, "−1 還是負數，不能存")
        editor.increment()
        XCTAssertTrue(editor.canSave)

        var counting = StockAdjustmentEditor(originalStock: -2)
        counting.setMode(.count)
        XCTAssertEqual(counting.countText, "", "超賣時盤點欄位是空的")
        counting.setCount("0")
        XCTAssertEqual(counting.stockDelta, 2)
        XCTAssertTrue(counting.canSave)
    }

    func testCountModeUsesDifferenceFromCurrentStock() {
        var editor = StockAdjustmentEditor(originalStock: 42)
        editor.setMode(.count)
        XCTAssertEqual(editor.countText, "42")
        XCTAssertEqual(editor.stockDelta, 0)
        editor.setCount("40")
        XCTAssertEqual(editor.stockDelta, -2)
        XCTAssertEqual(editor.newStock, 40)
        XCTAssertEqual(editor.reason, .inventoryLoss)
        editor.setCount("")
        XCTAssertFalse(editor.canSave, "空白不能存")
    }

    func testCountInputKeepsDigitsOnlyUpToNine() {
        var editor = StockAdjustmentEditor(originalStock: 0)
        editor.setMode(.count)
        editor.setCount("12a-3")
        XCTAssertEqual(editor.countText, "123")
        editor.setCount("1234567890")
        XCTAssertEqual(editor.countText, "123456789")
    }

    func testChangeCarriesCustomReasonOnlyForAdjustment() throws {
        let productId = UUID()
        let time = Date(timeIntervalSince1970: 100)
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.decrement()
        editor.decrement()
        editor.decrement()
        editor.selectReason(.adjustment)
        editor.customReason = " 試吃 "
        let change = try XCTUnwrap(editor.change(productId: productId, timestamp: time))
        XCTAssertEqual(change.change, -3)
        XCTAssertEqual(change.reason, .adjustment)
        XCTAssertEqual(change.customReason, "試吃")
        XCTAssertEqual(change.productId, productId)
        XCTAssertEqual(change.timestamp, time)

        editor.selectReason(.damaged)
        XCTAssertNil(try XCTUnwrap(editor.change(productId: productId, timestamp: time)).customReason)
    }

    func testManualStockMustBeZeroOrMoreUnlessUnchanged() {
        XCTAssertTrue(StockAdjustmentEditor.isManualStockAllowed(0, originalStock: -1))
        XCTAssertTrue(StockAdjustmentEditor.isManualStockAllowed(5, originalStock: -1))
        XCTAssertTrue(StockAdjustmentEditor.isManualStockAllowed(-1, originalStock: -1))
        XCTAssertFalse(StockAdjustmentEditor.isManualStockAllowed(-2, originalStock: -1))
        XCTAssertFalse(StockAdjustmentEditor.isManualStockAllowed(-1, originalStock: 3))
    }

    // MARK: - 增減數量直接打數字

    func testTypedMagnitudeKeepsPositiveDirection() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.setDeltaMagnitude("120")
        XCTAssertEqual(editor.stockDelta, 120)
        XCTAssertEqual(editor.deltaMagnitudeText, "120")
        XCTAssertFalse(editor.isDeltaNegative)
        XCTAssertEqual(editor.reason, .purchase)
    }

    func testToggleSignThenTypeGivesNegative() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.setDeltaMagnitude("3")
        editor.toggleSign()
        XCTAssertEqual(editor.stockDelta, -3)
        XCTAssertEqual(editor.reason, .inventoryLoss, "正負改變，原因換成減少的第一個")
        editor.setDeltaMagnitude("5")
        XCTAssertEqual(editor.stockDelta, -5, "打數字保留方向")
    }

    func testToggleSignAtZeroIsRemembered() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.toggleSign()
        XCTAssertTrue(editor.isDeltaNegative)
        XCTAssertEqual(editor.stockDelta, 0)
        editor.setDeltaMagnitude("5")
        XCTAssertEqual(editor.stockDelta, -5)
        editor.setDeltaMagnitude("")
        XCTAssertEqual(editor.stockDelta, 0, "刪光數字是 0")
        XCTAssertTrue(editor.isDeltaNegative, "方向還記得")
        XCTAssertEqual(editor.deltaMagnitudeText, "")
    }

    func testTypingKeepsDigitsOnlyUpToNine() {
        var editor = StockAdjustmentEditor(originalStock: 0)
        editor.setDeltaMagnitude("1a2-3 4567890")
        XCTAssertEqual(editor.deltaMagnitudeText, "123456789")
        XCTAssertEqual(editor.stockDelta, 123_456_789)
    }

    func testDecreaseBeyondStockCannotSave() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.toggleSign()
        editor.setDeltaMagnitude("12")
        XCTAssertEqual(editor.stockDelta, -12, "不自動改數字")
        XCTAssertEqual(editor.newStock, -2)
        XCTAssertFalse(editor.canSave)
        editor.setDeltaMagnitude("10")
        XCTAssertTrue(editor.canSave)
    }

    func testOversoldCannotToggleToNegative() {
        var editor = StockAdjustmentEditor(originalStock: -3)
        XCTAssertFalse(editor.canToggleSign)
        editor.toggleSign()
        XCTAssertFalse(editor.isDeltaNegative)
        XCTAssertTrue(StockAdjustmentEditor(originalStock: 0).canToggleSign)
    }

    func testStepButtonsUpdateDirection() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.decrement()
        XCTAssertTrue(editor.isDeltaNegative)
        XCTAssertEqual(editor.deltaMagnitudeText, "1")
        editor.increment()
        editor.increment()
        XCTAssertFalse(editor.isDeltaNegative)
        XCTAssertEqual(editor.stockDelta, 1)
        XCTAssertEqual(editor.deltaMagnitudeText, "1")
    }

    func testAboveMaxStockCannotSave() {
        var editor = StockAdjustmentEditor(originalStock: 5)
        editor.setDeltaMagnitude("999999999")
        XCTAssertFalse(editor.canSave, "調整後超過 9 位數")
        XCTAssertFalse(editor.canIncrement)
        editor.setDeltaMagnitude("999999994")
        XCTAssertTrue(editor.canSave)
    }
}
