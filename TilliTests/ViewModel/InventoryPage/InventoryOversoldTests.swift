//
//  InventoryOversoldTests.swift
//  TilliTests
//
//  超賣（庫存為負）的顯示與編輯規則。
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

    func testEditingNegativeStockComputesPositiveDelta() {
        let product = ProductModel.mock(stock: -2)
        let viewModel = AddNewProductViewModel(event: .mock(), products: [], transactionIndex: .empty, productToEdit: product)
        XCTAssertEqual(viewModel.stockEditor.quantity, "-2")
        viewModel.stockEditor.quantity = "5"
        XCTAssertEqual(viewModel.stockEditor.stockDelta, 7)
        XCTAssertEqual(viewModel.stockEditor.availableReasons, [.purchase, .returnIn, .adjustment])
    }

    func testQuantityInputKeepsOnlyUntouchedOversoldValue() {
        let negative = AddNewProductViewModel(event: .mock(), products: [], transactionIndex: .empty, productToEdit: .mock(stock: -2))
        XCTAssertEqual(negative.stockEditor.formatQuantity("-2"), "-2")
        XCTAssertEqual(negative.stockEditor.formatQuantity("-"), "")
        XCTAssertEqual(negative.stockEditor.formatQuantity("-3"), "3")
        XCTAssertEqual(negative.stockEditor.formatQuantity("-22"), "22")
        XCTAssertEqual(negative.stockEditor.formatQuantity("1-2"), "12")

        let normal = AddNewProductViewModel(event: .mock(), products: [], transactionIndex: .empty, productToEdit: .mock(stock: 3))
        XCTAssertEqual(normal.stockEditor.formatQuantity("-2"), "2")
    }

    func testManualStockMustBeZeroOrMoreUnlessUnchanged() {
        XCTAssertTrue(StockChangeEditor.isManualStockAllowed(0, originalStock: -1))
        XCTAssertTrue(StockChangeEditor.isManualStockAllowed(5, originalStock: -1))
        XCTAssertTrue(StockChangeEditor.isManualStockAllowed(-1, originalStock: -1))
        XCTAssertFalse(StockChangeEditor.isManualStockAllowed(-2, originalStock: -1))
        XCTAssertFalse(StockChangeEditor.isManualStockAllowed(-1, originalStock: 3))
    }

    private func oversoldEditor() -> AddNewProductViewModel {
        let category = CategoryModel.mock()
        let product = ProductModel.mock(stock: -1, categoryId: category.id)
        return AddNewProductViewModel(event: .mock(), categories: [category], products: [], transactionIndex: .empty, productToEdit: product)
    }

    func testEditingOversoldProductCannotSaveMoreNegativeStock() {
        let viewModel = oversoldEditor()
        viewModel.stockEditor.quantity = "-2"
        XCTAssertFalse(viewModel.isValid)
        XCTAssertNil(viewModel.createProductIfValid())
    }

    func testEditingOversoldProductCanSaveZeroOrUnchanged() {
        let viewModel = oversoldEditor()
        XCTAssertTrue(viewModel.isValid)
        XCTAssertEqual(viewModel.createProductIfValid()?.stock, -1)
        viewModel.stockEditor.quantity = "0"
        XCTAssertTrue(viewModel.isValid)
        XCTAssertEqual(viewModel.createProductIfValid()?.stock, 0)
        XCTAssertEqual(viewModel.stockEditor.stockDelta, 1)
    }

    func testEditingOversoldProductWithoutTouchingStockKeepsValueAndNoChange() {
        let viewModel = AddNewProductViewModel(event: .mock(), products: [], transactionIndex: .empty, productToEdit: .mock(stock: -1))
        XCTAssertTrue(viewModel.stockEditor.shouldShowOversoldHint)
        XCTAssertEqual(viewModel.stockEditor.stockDelta, 0)
        XCTAssertFalse(viewModel.stockEditor.shouldShowReasonPicker)
    }

    func testOversoldHintHiddenForNormalStock() {
        let viewModel = AddNewProductViewModel(event: .mock(), products: [], transactionIndex: .empty, productToEdit: .mock(stock: 3))
        XCTAssertFalse(viewModel.stockEditor.shouldShowOversoldHint)
    }

    func testDeviceNamesShownOnlyWhenMultipleDevices() {
        XCTAssertFalse(DeviceName.showsDeviceNames(["主機", "主機"]))
        XCTAssertTrue(DeviceName.showsDeviceNames(["主機", "幫手"]))
    }
}
