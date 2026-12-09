//
//  StockAdjustmentEditorTests.swift
//  TilliTests
//
//  調整庫存頁：增減／盤點兩種模式（數字鍵盤輸入）、原因依正負可選、能不能存。
//

import XCTest
@testable import Tilli

private extension StockAdjustmentEditor {
    /// 依序按數字鍵
    mutating func type(_ digits: String) {
        digits.forEach { appendDigit($0) }
    }
}

final class StockAdjustmentEditorTests: XCTestCase {

    func testPlusEnablesInboundReasonsOnly() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("1")
        XCTAssertTrue(editor.isReasonEnabled(.purchase))
        XCTAssertTrue(editor.isReasonEnabled(.returnIn))
        XCTAssertTrue(editor.isReasonEnabled(.adjustment))
        XCTAssertFalse(editor.isReasonEnabled(.inventoryLoss))
        XCTAssertFalse(editor.isReasonEnabled(.damaged))
    }

    func testMinusSwitchesDefaultReasonToInventoryLoss() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("1")
        editor.selectReason(.returnIn)
        editor.toggleSign()
        XCTAssertEqual(editor.stockDelta, -1)
        XCTAssertEqual(editor.reason, .inventoryLoss, "退貨入庫不能用在減少，換成減少的第一個")
    }

    func testDisabledReasonCannotBeSelected() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("1")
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
        editor.type("1")
        editor.selectReason(.adjustment)
        editor.toggleSign()
        XCTAssertEqual(editor.reason, .adjustment, "其他調整兩個方向都能選，不換")
    }

    func testAdjustmentNeedsNonBlankCustomReason() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("1")
        editor.selectReason(.adjustment)
        editor.customReason = "  "
        XCTAssertFalse(editor.canSave)
        editor.customReason = "送樣品"
        XCTAssertTrue(editor.canSave)
    }

    func testOversoldNeedsZeroOrMoreToSave() {
        var editor = StockAdjustmentEditor(originalStock: -2)
        XCTAssertTrue(editor.isOversold)
        editor.type("1")
        XCTAssertFalse(editor.canSave, "−1 還是負數，不能存")
        editor.type("2")
        XCTAssertEqual(editor.stockDelta, 12)
        editor.deleteLastDigit()
        editor.deleteLastDigit()
        editor.type("2")
        XCTAssertEqual(editor.newStock, 0)
        XCTAssertTrue(editor.canSave)

        var counting = StockAdjustmentEditor(originalStock: -2)
        counting.setMode(.count)
        XCTAssertEqual(counting.countText, "", "超賣時盤點欄位是空的")
        counting.type("0")
        XCTAssertEqual(counting.stockDelta, 2)
        XCTAssertTrue(counting.canSave)
    }

    func testCountModeUsesDifferenceFromCurrentStock() {
        var editor = StockAdjustmentEditor(originalStock: 42)
        editor.setMode(.count)
        XCTAssertEqual(editor.countText, "42")
        XCTAssertEqual(editor.stockDelta, 0)
        editor.type("40")
        XCTAssertEqual(editor.stockDelta, -2)
        XCTAssertEqual(editor.newStock, 40)
        XCTAssertEqual(editor.reason, .inventoryLoss)
        editor.deleteLastDigit()
        editor.deleteLastDigit()
        XCTAssertFalse(editor.canSave, "空白不能存")
    }

    func testChangeCarriesCustomReasonOnlyForAdjustment() throws {
        let productId = UUID()
        let time = Date(timeIntervalSince1970: 100)
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.toggleSign()
        editor.type("3")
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

    // MARK: - 增減數量：件數＋方向

    func testTypedMagnitudeKeepsPositiveDirection() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("120")
        XCTAssertEqual(editor.stockDelta, 120)
        XCTAssertFalse(editor.isDeltaNegative)
        XCTAssertEqual(editor.reason, .purchase)
    }

    func testToggleSignFlipsDirectionAndReason() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("3")
        editor.toggleSign()
        XCTAssertEqual(editor.stockDelta, -3)
        XCTAssertEqual(editor.reason, .inventoryLoss, "正負改變，原因換成減少的第一個")
        editor.toggleSign()
        XCTAssertEqual(editor.stockDelta, 3)
    }

    func testToggleSignAtZeroIsRemembered() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.toggleSign()
        XCTAssertTrue(editor.isDeltaNegative)
        XCTAssertEqual(editor.stockDelta, 0)
        editor.type("5")
        XCTAssertEqual(editor.stockDelta, -5)
        editor.deleteLastDigit()
        XCTAssertEqual(editor.stockDelta, 0, "刪光數字是 0")
        XCTAssertTrue(editor.isDeltaNegative, "方向還記得")
    }

    func testDecreaseBeyondStockCannotSave() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.toggleSign()
        editor.type("12")
        XCTAssertEqual(editor.stockDelta, -12, "不自動改數字")
        XCTAssertEqual(editor.newStock, -2)
        XCTAssertFalse(editor.canSave)
        editor.deleteLastDigit()
        XCTAssertTrue(editor.canSave)
    }

    func testOversoldCannotToggleToNegative() {
        var editor = StockAdjustmentEditor(originalStock: -3)
        XCTAssertFalse(editor.canToggleSign)
        editor.toggleSign()
        XCTAssertFalse(editor.isDeltaNegative)
        XCTAssertTrue(StockAdjustmentEditor(originalStock: 0).canToggleSign)
    }

    func testAboveMaxStockCannotSave() {
        var editor = StockAdjustmentEditor(originalStock: 5)
        editor.type("999999999")
        XCTAssertFalse(editor.canSave, "調整後超過 9 位數")
        editor.deleteLastDigit()
        XCTAssertTrue(editor.canSave)
    }

    // MARK: - 數字鍵盤

    func testFirstDigitReplacesPrefilledCount() {
        var editor = StockAdjustmentEditor(originalStock: 42)
        editor.setMode(.count)
        editor.type("38")
        XCTAssertEqual(editor.countText, "38", "不是 4238")
        XCTAssertEqual(editor.stockDelta, -4)
    }

    func testDigitsAppendAfterFirst() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("12")
        editor.type("0")
        XCTAssertEqual(editor.deltaMagnitudeText, "120")
        XCTAssertEqual(editor.stockDelta, 120)
    }

    func testLeadingZeroDropped() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("0")
        editor.type("05")
        XCTAssertEqual(editor.deltaMagnitudeText, "5")

        var counting = StockAdjustmentEditor(originalStock: -3)
        counting.setMode(.count)
        counting.type("007")
        XCTAssertEqual(counting.countText, "7")
    }

    func testDeleteEndsReplacing() {
        var editor = StockAdjustmentEditor(originalStock: 42)
        editor.setMode(.count)
        editor.deleteLastDigit()
        editor.type("1")
        XCTAssertEqual(editor.countText, "41", "先刪一位後，再打的數字接在後面")
    }

    func testDeleteToEmpty() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("5")
        editor.deleteLastDigit()
        editor.deleteLastDigit()
        XCTAssertEqual(editor.stockDelta, 0)
        XCTAssertEqual(editor.deltaMagnitudeText, "")

        var counting = StockAdjustmentEditor(originalStock: 4)
        counting.setMode(.count)
        counting.deleteLastDigit()
        XCTAssertEqual(counting.countText, "")
        XCTAssertFalse(counting.canSave)
    }

    func testSwitchingModeReplacesAgain() {
        var editor = StockAdjustmentEditor(originalStock: 10)
        editor.type("3")
        editor.setMode(.count)
        editor.setMode(.delta)
        editor.type("7")
        XCTAssertEqual(editor.deltaMagnitudeText, "7")
    }

    func testTenthDigitIgnored() {
        var editor = StockAdjustmentEditor(originalStock: 0)
        editor.type("1234567890")
        XCTAssertEqual(editor.deltaMagnitudeText, "123456789")
        editor.setMode(.count)
        editor.type("9876543210")
        XCTAssertEqual(editor.countText, "987654321")
    }

    func testToggleSignKeepsTypingAppending() {
        var editor = StockAdjustmentEditor(originalStock: 50)
        editor.type("1")
        editor.toggleSign()
        editor.type("2")
        XCTAssertEqual(editor.stockDelta, -12, "± 不會讓下一個數字取代")
    }
}
