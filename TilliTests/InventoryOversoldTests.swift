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
        let viewModel = AddNewProductViewModel(event: .mock(), productToEdit: product)
        XCTAssertEqual(viewModel.quantity, "-2")
        viewModel.quantity = "5"
        XCTAssertEqual(viewModel.stockDelta, 7)
        XCTAssertEqual(viewModel.availableReasons, [.purchase, .returnIn, .adjustment])
    }

    func testQuantityInputKeepsOnlyUntouchedOversoldValue() {
        let negative = AddNewProductViewModel(event: .mock(), productToEdit: .mock(stock: -2))
        XCTAssertEqual(negative.validateAndFormatQuantity("-2"), "-2")
        XCTAssertEqual(negative.validateAndFormatQuantity("-"), "")
        XCTAssertEqual(negative.validateAndFormatQuantity("-3"), "3")
        XCTAssertEqual(negative.validateAndFormatQuantity("-22"), "22")
        XCTAssertEqual(negative.validateAndFormatQuantity("1-2"), "12")

        let normal = AddNewProductViewModel(event: .mock(), productToEdit: .mock(stock: 3))
        XCTAssertEqual(normal.validateAndFormatQuantity("-2"), "2")
    }

    func testManualStockMustBeZeroOrMoreUnlessUnchanged() {
        XCTAssertTrue(AddNewProductViewModel.isManualStockAllowed(0, originalStock: -1))
        XCTAssertTrue(AddNewProductViewModel.isManualStockAllowed(5, originalStock: -1))
        XCTAssertTrue(AddNewProductViewModel.isManualStockAllowed(-1, originalStock: -1))
        XCTAssertFalse(AddNewProductViewModel.isManualStockAllowed(-2, originalStock: -1))
        XCTAssertFalse(AddNewProductViewModel.isManualStockAllowed(-1, originalStock: 3))
    }

    private func oversoldEditor() -> AddNewProductViewModel {
        let category = CategoryModel.mock()
        let product = ProductModel.mock(stock: -1, categoryId: category.id)
        return AddNewProductViewModel(event: .mock(), categories: [category], productToEdit: product)
    }

    func testEditingOversoldProductCannotSaveMoreNegativeStock() {
        let viewModel = oversoldEditor()
        viewModel.quantity = "-2"
        XCTAssertFalse(viewModel.isValid)
        XCTAssertNil(viewModel.createProductIfValid())
    }

    func testEditingOversoldProductCanSaveZeroOrUnchanged() {
        let viewModel = oversoldEditor()
        XCTAssertTrue(viewModel.isValid)
        XCTAssertEqual(viewModel.createProductIfValid()?.stock, -1)
        viewModel.quantity = "0"
        XCTAssertTrue(viewModel.isValid)
        XCTAssertEqual(viewModel.createProductIfValid()?.stock, 0)
        XCTAssertEqual(viewModel.stockDelta, 1)
    }

    func testEditingOversoldProductWithoutTouchingStockKeepsValueAndNoChange() {
        let viewModel = AddNewProductViewModel(event: .mock(), productToEdit: .mock(stock: -1))
        XCTAssertTrue(viewModel.shouldShowOversoldHint)
        XCTAssertEqual(viewModel.stockDelta, 0)
        XCTAssertFalse(viewModel.shouldShowReasonPicker)
    }

    func testOversoldHintHiddenForNormalStock() {
        let viewModel = AddNewProductViewModel(event: .mock(), productToEdit: .mock(stock: 3))
        XCTAssertFalse(viewModel.shouldShowOversoldHint)
    }

    func testDeviceNamesShownOnlyWhenMultipleDevices() {
        XCTAssertFalse(DeviceName.showsDeviceNames(["主機", "主機"]))
        XCTAssertTrue(DeviceName.showsDeviceNames(["主機", "幫手"]))
    }
}
