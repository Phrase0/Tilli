//
//  InventoryLedgerTests.swift
//  TilliTests
//
//  庫存 = 該商品所有異動加總（可為負數）；重複作廢只有「有效作廢」的回流會計入。
//

import XCTest
@testable import Tilli

final class InventoryLedgerTests: XCTestCase {

    private let product = UUID()

    private func change(
        _ amount: Int,
        reason: InventoryChangeReason = .purchase,
        transactionId: UUID? = nil,
        voidId: UUID? = nil,
        productId: UUID? = nil
    ) -> InventoryChangeModel {
        InventoryChangeModel(
            productId: productId ?? product,
            change: amount,
            reason: reason,
            customReason: nil,
            transactionId: transactionId,
            timestamp: Date(),
            voidId: voidId
        )
    }

    private func voidModel(id: UUID = UUID(), transactionId: UUID, at seconds: TimeInterval, restocked: Bool) -> TransactionVoidModel {
        TransactionVoidModel(
            id: id,
            transactionId: transactionId,
            eventId: UUID(),
            voidedAt: Date(timeIntervalSince1970: seconds),
            reason: .inputError,
            note: nil,
            restocked: restocked
        )
    }

    func testStockIsSumOfChanges() {
        let changes = [change(10), change(-3, reason: .salesOut), change(-2, reason: .salesOut)]
        XCTAssertEqual(InventoryLedger.stock(changes: changes, voidIndex: .empty)[product], 5)
    }

    func testOversoldStockIsNegativeNotClamped() {
        let changes = [change(10), change(-6, reason: .salesOut), change(-6, reason: .salesOut)]
        XCTAssertEqual(InventoryLedger.stock(changes: changes, voidIndex: .empty)[product], -2)
    }

    func testStockIsGroupedByProduct() {
        let other = UUID()
        let changes = [change(10), change(4, productId: other)]
        let result = InventoryLedger.stock(changes: changes, voidIndex: .empty)
        XCTAssertEqual(result[product], 10)
        XCTAssertEqual(result[other], 4)
    }

    func testOnlyEffectiveVoidRestockCounts() {
        let tx = UUID()
        let v1 = voidModel(transactionId: tx, at: 1000, restocked: true)
        let v2 = voidModel(transactionId: tx, at: 2000, restocked: true)
        let changes = [
            change(10),
            change(-1, reason: .salesOut, transactionId: tx),
            change(1, reason: .voidRestock, transactionId: tx, voidId: v1.id),
            change(1, reason: .voidRestock, transactionId: tx, voidId: v2.id)
        ]
        let index = TransactionVoidIndex(voids: [v2, v1])
        XCTAssertEqual(InventoryLedger.stock(changes: changes, voidIndex: index)[product], 10)
    }

    func testEffectiveVoidWithoutRestockDoesNotRestock() {
        let tx = UUID()
        let v1 = voidModel(transactionId: tx, at: 1000, restocked: false)
        let v2 = voidModel(transactionId: tx, at: 2000, restocked: true)
        let changes = [
            change(10),
            change(-1, reason: .salesOut, transactionId: tx),
            change(1, reason: .voidRestock, transactionId: tx, voidId: v2.id)
        ]
        let index = TransactionVoidIndex(voids: [v1, v2])
        XCTAssertEqual(InventoryLedger.stock(changes: changes, voidIndex: index)[product], 9)
    }

    func testRestockWithoutVoidIdStillCounts() {
        let tx = UUID()
        let v = voidModel(transactionId: tx, at: 1000, restocked: true)
        let changes = [
            change(10),
            change(-1, reason: .salesOut, transactionId: tx),
            change(1, reason: .voidRestock, transactionId: tx, voidId: nil)
        ]
        XCTAssertEqual(InventoryLedger.stock(changes: changes, voidIndex: TransactionVoidIndex(voids: [v]))[product], 10)
    }
}
