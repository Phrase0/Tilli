//
//  InventoryOversoldTests.swift
//  TilliTests
//
//  超賣（庫存為負）的顯示規則；手動調整的規則在 `StockAdjustmentEditorTests`。
//

import XCTest
@testable import Tilli

final class InventoryOversoldTests: XCTestCase {

    private func item(stock: Int) -> InventoryProductItem {
        InventoryProductItem(id: UUID(), product: .mock(stock: stock), changes: [])
    }

    func testNegativeStockIsOversold() {
        let oversold = item(stock: -2)
        XCTAssertTrue(oversold.isOversold)
        XCTAssertEqual(oversold.oversoldCount, 2)
    }

    func testZeroAndPositiveStockAreNotOversold() {
        XCTAssertFalse(item(stock: 0).isOversold)
        XCTAssertFalse(item(stock: 5).isOversold)
        XCTAssertEqual(item(stock: 0).oversoldCount, 0)
    }

    @MainActor
    func testNegativeStockIsOutOfStock() {
        let viewModel = POSViewModel(dataSource: EventDataSource(event: .mock()), defaults: UserDefaults(suiteName: "InventoryOversoldTests")!)
        XCTAssertTrue(viewModel.isOutOfStock(.mock(stock: -2)))
        XCTAssertTrue(viewModel.isOutOfStock(.mock(stock: 0)))
        XCTAssertFalse(viewModel.isOutOfStock(.mock(stock: 1)))
    }

    /// 編輯表單沒有庫存欄（庫存只從調整面板改）：超賣商品改別的欄位，庫存照原值存
    func testEditingOversoldProductKeepsNegativeStock() {
        let category = CategoryModel.mock()
        let product = ProductModel.mock(stock: -1, categoryId: category.id)
        let viewModel = AddNewProductViewModel(event: .mock(), categories: [category], products: [],
                                               transactionIndex: .empty, productToEdit: product)
        XCTAssertTrue(viewModel.isValid)
        XCTAssertEqual(viewModel.createProductIfValid()?.stock, -1)
    }

    func testDeviceNamesShownOnlyWhenMultipleDevices() {
        XCTAssertFalse(DeviceName.showsDeviceNames(["主機", "主機"]))
        XCTAssertTrue(DeviceName.showsDeviceNames(["主機", "幫手"]))
    }
}
