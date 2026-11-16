//
//  ProductDeletionGuardTests.swift
//  TilliTests
//
//  Created by Peiyun on 2026/9/13.
//
//  刪除商品的守衛：有交易紀錄就拒絕，不改做別的事。
//

import XCTest
import CoreData
import UIKit
@testable import Tilli

final class ProductDeletionGuardTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var repository: ProductRepository!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        repository = ProductRepository(container: container)
    }

    override func tearDown() {
        repository = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures（直接建 entity，避開 repository 的 Auth 依賴）

    @discardableResult
    private func makeEvent() -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        return event
    }

    private func makeCategory(in event: CDEventEntity) -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "測試類別"
        category.createdAt = Date()
        category.isDisabled = false
        category.sortOrder = 0
        category.event = event
        return category
    }

    private func makeProduct(in category: CDCategoryEntity, event: CDEventEntity) -> CDProductEntity {
        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = "測試商品"
        product.price = NSDecimalNumber(value: 100)
        product.stock = 10
        product.categoryId = category.id
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = Date()
        product.category = category
        return product
    }

    private func makeTransaction(
        in event: CDEventEntity,
        selling product: CDProductEntity,
        category: CDCategoryEntity
    ) {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(value: 100)
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date()
        transaction.items = [
            .mock(productId: product.id, categoryId: category.id, quantity: 1)
        ]
        transaction.event = event
    }

    // MARK: - ⭐ 守衛只拒絕，不偷偷做別的事

    func testDeletingProductWithTransactionsFailsAndDoesNotDisableIt() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeTransaction(in: event, selling: product, category: category)
        try context.save()

        let productId = product.id
        let result = repository.deleteProduct(productId)

        // 必須是誠實失敗
        guard case .failed = result else {
            return XCTFail("有交易的商品應回傳 .failed，實際為 \(result)")
        }

        // ⭐ 最關鍵的一條：改動前這裡會被靜默設成 isDisabled = true，
        //    呼叫端以為刪掉了、實際上資料還在而且狀態被改了
        XCTAssertFalse(product.isDisabled, "守衛不可以偷偷把商品改成停用")
        XCTAssertFalse(product.isDeleted, "商品不該被刪除")
        XCTAssertFalse(product.hasChanges, "純粹被拒絕的刪除不該改動任何欄位")
    }

    func testDeletingProductWithoutTransactionsSucceeds() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        try context.save()

        let productId = product.id
        let result = repository.deleteProduct(productId)

        guard case .deleted = result else {
            return XCTFail("沒有交易的商品應可刪除，實際為 \(result)")
        }

        XCTAssertNotNil(product.deletedAt, "商品只標記 deletedAt")
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", productId as CVarArg))
        XCTAssertEqual(try context.fetch(request).count, 0, "一般讀取看不到已刪除的商品")
    }

    func testDeletingUnknownProductFails() {
        let result = repository.deleteProduct(UUID())

        guard case .failed = result else {
            return XCTFail("找不到的商品應回傳 .failed，實際為 \(result)")
        }
    }

    // MARK: - 交易索引用的是快照

    func testOtherEventsTransactionsDoNotBlockDeletion() throws {
        // 另一個場次賣過「同一個 productId」不該擋住這個場次的刪除
        let eventA = makeEvent()
        let categoryA = makeCategory(in: eventA)
        let productA = makeProduct(in: categoryA, event: eventA)

        let eventB = makeEvent()
        let categoryB = makeCategory(in: eventB)
        let productB = makeProduct(in: categoryB, event: eventB)
        makeTransaction(in: eventB, selling: productB, category: categoryB)

        try context.save()

        let result = repository.deleteProduct(productA.id)

        guard case .deleted = result else {
            return XCTFail("別的場次的交易不該擋住刪除，實際為 \(result)")
        }
    }

    // MARK: - 庫存異動保留

    func testDeletingProductKeepsItsInventoryChanges() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)

        let change = CDInventoryChangeEntity(context: context)
        change.id = UUID()
        change.productId = product.id
        change.change = 10
        change.reason = InventoryChangeReason.purchase.rawValue
        change.timestamp = Date()
        change.event = event
        change.product = product
        try context.save()

        _ = repository.deleteProduct(product.id)

        let request: NSFetchRequest<CDInventoryChangeEntity> = CDInventoryChangeEntity.fetchRequest()
        XCTAssertEqual(try context.fetch(request).count, 1, "庫存異動永遠不刪")
    }

    // MARK: - 被套餐／組合使用：確認後連帶處理，同一次存檔

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func setBundles(_ bundles: [BundleModel], on event: CDEventEntity) throws {
        event.bundlesData = try JSONEncoder().encode(bundles)
    }

    func testDeleteProductCascadesToBundlesInOneSave() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(in: category, event: event)
        let b = makeProduct(in: category, event: event)
        let c = makeProduct(in: category, event: event)
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a.id, b.id])
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a.id, b.id, c.id])
        let unrelated = BundleModel.fixedMock(name: "別的套餐", productIds: [b.id, c.id])
        try setBundles([teaSet, combo, unrelated], on: event)
        try context.save()

        let result = repository.deleteProduct(a.id, now: now)

        guard case .deleted = result else { return XCTFail("應可刪除，實際為 \(result)") }
        XCTAssertFalse(context.hasChanges, "商品與套餐同一次存檔")
        XCTAssertEqual(a.deletedAt, now)
        XCTAssertEqual(a.updatedAt, now)
        let stored = Dictionary(uniqueKeysWithValues: event.storedBundles.map { ($0.id, $0) })
        XCTAssertEqual(stored[teaSet.id]?.deletedAt, now, "套餐一併刪除")
        XCTAssertEqual(stored[teaSet.id]?.updatedAt, now)
        XCTAssertNil(stored[combo.id]?.deletedAt, "組合候選仍足夠，保留")
        XCTAssertEqual(stored[combo.id]?.productIds, [b.id, c.id], "組合拿掉被刪的商品")
        XCTAssertEqual(stored[combo.id]?.updatedAt, now)
        XCTAssertNil(stored[unrelated.id]?.deletedAt)
        XCTAssertNotEqual(stored[unrelated.id]?.updatedAt, now, "沒用到的套餐不動")
    }

    func testDeleteProductDeletesBundlePhotoAfterSave() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(in: category, event: event)
        let b = makeProduct(in: category, event: event)
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a.id, b.id])
        try setBundles([teaSet], on: event)
        try context.save()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        XCTAssertTrue(BundleImageStore.save(image, for: teaSet.id))
        defer { BundleImageStore.delete(for: teaSet.id) }

        _ = repository.deleteProduct(a.id, now: now)

        XCTAssertNil(BundleImageStore.data(for: teaSet.id), "連帶刪除的套餐照片立刻刪檔")
    }

    func testProductWithTransactionStillCannotBeDeleted() throws {
        let event = makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(in: category, event: event)
        let b = makeProduct(in: category, event: event)
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a.id, b.id])
        try setBundles([teaSet], on: event)
        makeTransaction(in: event, selling: a, category: category)
        try context.save()

        let result = repository.deleteProduct(a.id, now: now)

        guard case .failed = result else { return XCTFail("有交易的商品應回傳 .failed，實際為 \(result)") }
        XCTAssertNil(a.deletedAt)
        XCTAssertEqual(event.storedBundles, [teaSet], "套餐不動")
    }
}
