//
//  POSCartTests.swift
//  TilliTests
//
//  收銀頁的兩個值型別：購物車操作（`POSCart`）與折扣選取（`POSDiscountSelection`）。
//

import XCTest
@testable import Tilli

final class POSCartTests: XCTestCase {

    func testPOSCartIncrementRespectsStock() {
        let product = ProductModel.mock(name: "大福", stock: 2)
        var cart = POSCart()

        XCTAssertTrue(cart.addProduct(product))
        XCTAssertTrue(cart.addProduct(product))
        XCTAssertFalse(cart.addProduct(product), "沒有剩餘庫存就不加")
        XCTAssertEqual(cart.quantity(ofProduct: product.id), 2)
    }

    func testPOSCartProductStockIsSharedWithBundleLines() {
        let mochi = ProductModel.mock(name: "大福", stock: 2)
        let tea = ProductModel.mock(name: "茶", stock: 5)
        let set = BundleModel.fixedMock(price: 80, productIds: [mochi.id, tea.id])
        var cart = POSCart()

        cart.addBundle(set)
        XCTAssertEqual(cart.bundleQuantity(set.id), 1)
        XCTAssertTrue(cart.addProduct(mochi))
        XCTAssertFalse(cart.addProduct(mochi), "套餐行佔掉一個，單點只剩一個")
    }

    func testPOSCartBundleLineSnapshotsAndCountsDown() {
        let set = BundleModel.fixedMock(name: "下午茶", price: 80)
        var cart = POSCart()
        cart.addBundle(set)
        cart.addBundle(set)

        let line = cart.cart.bundleLines[set.id]
        XCTAssertEqual(line?.quantity, 2)
        XCTAssertEqual(line?.nameAtAdd, "下午茶")
        XCTAssertEqual(line?.priceAtAdd, 80)

        cart.removeBundle(set.id)
        XCTAssertEqual(cart.bundleQuantity(set.id), 1)
        cart.removeBundle(set.id)
        XCTAssertNil(cart.cart.bundleLines[set.id])
    }

    func testPOSCartDecrementToZeroRemovesTheProduct() {
        let product = ProductModel.mock(stock: 5)
        var cart = POSCart()
        cart.addProduct(product)
        cart.addProduct(product)
        cart.removeProduct(product.id)
        XCTAssertEqual(cart.quantity(ofProduct: product.id), 1)
        cart.removeProduct(product.id)
        XCTAssertNil(cart.cart.productQuantities[product.id])
        XCTAssertTrue(cart.isEmpty)
    }

    func testPOSCartCancelledCombosClearWhenCartEmpties() {
        let product = ProductModel.mock(stock: 5)
        let comboId = UUID()
        var cart = POSCart()
        cart.addProduct(product)
        cart.toggleComboCancelled(comboId)
        XCTAssertEqual(cart.cart.cancelledComboIds, [comboId])

        cart.removeProduct(product.id)
        XCTAssertTrue(cart.cart.cancelledComboIds.isEmpty, "取消組合只對這位客人有效")
    }

    func testPOSCartRemovingInvalidLinesTrimsToRemainingStock() {
        let gone = ProductModel.mock(stock: 5)
        let short = ProductModel.mock(stock: 5)
        let set = BundleModel.fixedMock(price: 80)
        var cart = POSCart()
        cart.addProduct(gone)
        for _ in 0..<3 { cart.addProduct(short) }
        cart.addBundle(set)

        cart.remove(
            invalidBundleLines: [InvalidBundleLine(bundleId: set.id, name: "套餐", reason: .deleted)],
            invalidProductLines: [
                InvalidProductLine(productId: gone.id, name: "下架", reason: .unavailable),
                InvalidProductLine(productId: short.id, name: "不足", reason: .insufficientStock(remaining: 1))
            ]
        )

        XCTAssertEqual(cart.bundleQuantity(set.id), 0)
        XCTAssertEqual(cart.quantity(ofProduct: gone.id), 0)
        XCTAssertEqual(cart.quantity(ofProduct: short.id), 1)
    }
}

final class POSDiscountSelectionValueTests: XCTestCase {

    func testSelectionTogglesOnePerTypeAndListsPercentageFirst() {
        let ten = DiscountModel.percentage(10)
        let twenty = DiscountModel.percentage(20)
        let fifty = DiscountModel.amount(50)
        let all = [fifty, twenty, ten]
        var selection = POSDiscountSelection()

        selection.toggle(fifty)
        selection.toggle(ten)
        selection.toggle(twenty)
        XCTAssertFalse(selection.isSelected(ten), "同一區只能選一個")
        XCTAssertTrue(selection.isSelected(twenty))
        XCTAssertEqual(selection.selectedDiscounts(in: all).map(\.id), [twenty.id, fifty.id])

        selection.toggle(twenty)
        XCTAssertEqual(selection.selectedDiscounts(in: all).map(\.id), [fifty.id], "再點一次取消")

        selection.clear()
        XCTAssertTrue(selection.selectedDiscounts(in: all).isEmpty)
    }

    func testSelectionIgnoresDiscountsNoLongerOnTheEvent() {
        let removed = DiscountModel.amount(30)
        var selection = POSDiscountSelection()
        selection.toggle(removed)
        XCTAssertNil(selection.selected(.amount, in: [.amount(10)]))
    }

    func testOptionsAreSortedAscendingPerType() {
        let all: [DiscountModel] = [.percentage(20), .amount(50), .percentage(5), .amount(10)]
        XCTAssertEqual(POSDiscountSelection.options(.percentage, in: all).map(\.value), [5, 20])
        XCTAssertEqual(POSDiscountSelection.options(.amount, in: all).map(\.value), [10, 50])
    }
}
