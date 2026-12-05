//
//  InventoryValueTypeTests.swift
//  TilliTests
//
//  管理商品頁與商品表單的值型別：套餐摘要（`InventoryBundleSummary`）與庫存異動輸入（`StockChangeEditor`）。
//

import XCTest
@testable import Tilli

final class InventoryBundleSummaryTests: XCTestCase {

    private let category = CategoryModel.mock(name: "點心")

    private func product(_ name: String, stock: Int) -> ProductModel {
        ProductModel.mock(name: name, stock: stock, categoryId: category.id)
    }

    func testBundleSummarySplitsKindsAndAppliesSearch() {
        let mochi = product("大福", stock: 5)
        let tea = product("抹茶", stock: 5)
        let fixed = BundleModel.mock(name: "下午茶套餐", mode: .fixed, productIds: [mochi.id, tea.id], sortOrder: 1)
        let combo = BundleModel.mock(name: "任選兩件", mode: .chooseAny(count: 2), productIds: [mochi.id, tea.id], sortOrder: 0)

        let all = InventoryBundleSummary(bundles: [fixed, combo], products: [mochi, tea],
                                         categories: [category], searchText: "")
        XCTAssertEqual(all.fixedBundles.map(\.id), [fixed.id])
        XCTAssertEqual(all.comboBundles.map(\.id), [combo.id])

        let searched = InventoryBundleSummary(bundles: [fixed, combo], products: [mochi, tea],
                                              categories: [category], searchText: "下午")
        XCTAssertEqual(searched.fixedBundles.map(\.id), [fixed.id])
        XCTAssertTrue(searched.comboBundles.isEmpty)
    }

    func testBundleSummaryTextListsMembersAndComboCount() {
        let mochi = product("大福", stock: 5)
        let tea = product("抹茶", stock: 5)
        let fixed = BundleModel.mock(mode: .fixed, productIds: [mochi.id, tea.id])
        let combo = BundleModel.mock(mode: .chooseAny(count: 2), productIds: [mochi.id, tea.id])
        let summary = InventoryBundleSummary(bundles: [fixed, combo], products: [mochi, tea],
                                             categories: [category], searchText: "")

        let names = fixed.memberNames(in: [mochi, tea])
        XCTAssertEqual(summary.summary(fixed), names)
        XCTAssertEqual(summary.summary(combo), String.localized("bundleComboSummary \(2) \(names)"))
    }

    func testBundleWarningForOutOfStockMemberButNotForDisabledBundle() {
        let mochi = product("大福", stock: 0)
        let tea = product("抹茶", stock: 5)
        let fixed = BundleModel.mock(mode: .fixed, productIds: [mochi.id, tea.id])
        var disabled = fixed
        disabled.isDisabled = true
        let combo = BundleModel.mock(mode: .chooseAny(count: 6), productIds: [mochi.id, tea.id])
        let summary = InventoryBundleSummary(bundles: [fixed, combo], products: [mochi, tea],
                                             categories: [category], searchText: "")

        XCTAssertEqual(summary.warning(fixed), BundleUnavailableReason.memberOutOfStock(productName: "大福").displayText)
        XCTAssertNil(summary.warning(disabled), "已下架的列不重複顯示原因")
        XCTAssertEqual(summary.warning(combo), ComboWarning(availableStock: 5, required: 6).displayText)
    }
}

final class StockChangeEditorTests: XCTestCase {

    func testNewProductRecordsInitialStockAsPurchase() throws {
        var editor = StockChangeEditor(editing: nil)
        XCTAssertEqual(editor.quantity, "")
        XCTAssertFalse(editor.shouldShowReasonPicker, "新增商品不選原因")

        editor.quantity = "12"
        let productId = UUID()
        let change = try XCTUnwrap(editor.change(productId: productId, timestamp: Date(timeIntervalSince1970: 0)))
        XCTAssertEqual(change.change, 12)
        XCTAssertEqual(change.reason, .purchase)
        XCTAssertEqual(change.productId, productId)

        editor.quantity = "0"
        XCTAssertNil(editor.change(productId: productId, timestamp: Date()), "初始庫存 0 不記異動")
    }

    func testEditingRecordsDeltaWithChosenReason() throws {
        var editor = StockChangeEditor(editing: ProductModel.mock(stock: 10))
        XCTAssertEqual(editor.quantity, "10")
        XCTAssertNil(editor.change(productId: UUID(), timestamp: Date()), "沒有變化不記異動")

        editor.quantity = "7"
        editor.updateDefaultReasonIfNeeded()
        XCTAssertEqual(editor.stockDelta, -3)
        XCTAssertEqual(editor.stockDeltaText, "-3")
        XCTAssertTrue(editor.shouldShowReasonPicker)
        XCTAssertEqual(editor.reason, .inventoryLoss, "減少時預設第一個減少原因")

        editor.reason = .adjustment
        editor.customReason = "試吃"
        let change = try XCTUnwrap(editor.change(productId: UUID(), timestamp: Date()))
        XCTAssertEqual(change.change, -3)
        XCTAssertEqual(change.reason, .adjustment)
        XCTAssertEqual(change.customReason, "試吃")

        editor.reason = .damaged
        XCTAssertNil(try XCTUnwrap(editor.change(productId: UUID(), timestamp: Date())).customReason,
                     "只有其他調整帶自訂原因")
    }

    func testOversoldOriginalValueIsKeptUntilEdited() {
        let editor = StockChangeEditor(editing: ProductModel.mock(stock: -2))
        XCTAssertTrue(editor.shouldShowOversoldHint)
        XCTAssertEqual(editor.formatQuantity("-2"), "-2", "沒動過的超賣原值照樣顯示")
        XCTAssertEqual(editor.formatQuantity("-25"), "25", "一動就只剩數字")
        XCTAssertEqual(editor.newStock, -2)

        XCTAssertFalse(StockChangeEditor(editing: nil).shouldShowOversoldHint)
        XCTAssertEqual(StockChangeEditor(editing: nil).formatQuantity("1234567890"), "123456789", "最多 9 位")
    }

    func testManualStockMustBeNonNegativeUnlessUnchangedOversold() {
        var editor = StockChangeEditor(editing: ProductModel.mock(stock: 3))
        editor.quantity = "-1"
        XCTAssertNil(editor.newStock)
        editor.quantity = "abc"
        XCTAssertNil(editor.newStock)
        editor.quantity = "4"
        XCTAssertEqual(editor.newStock, 4)
    }
}
