//
//  SoftDeleteTests.swift
//  TilliTests
//
//  場次、類別、商品軟刪除：只標 deletedAt，交易、作廢、庫存異動永遠不動，所有讀取排除已刪除。
//

import XCTest
import CoreData
@testable import Tilli

final class SoftDeleteTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventRepository: EventRepository!
    private var productRepository: ProductRepository!
    private var context: NSManagedObjectContext { container.viewContext }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        eventRepository = EventRepository(container: container)
        productRepository = ProductRepository(container: container)
    }

    override func tearDown() {
        productRepository = nil
        eventRepository = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures（直接建 entity）

    private func makeEvent(title: String = "測試場次", bundles: [BundleModel] = []) throws -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        event.insertBundles(bundles)
        return event
    }

    private func makeCategory(name: String = "測試類別", in event: CDEventEntity, sortOrder: Int16 = 0) -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.isDisabled = false
        category.sortOrder = sortOrder
        category.eventId = event.id
        return category
    }

    @discardableResult
    private func makeProduct(name: String = "測試商品", in category: CDCategoryEntity, event: CDEventEntity) -> CDProductEntity {
        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = name
        product.price = NSDecimalNumber(value: 100)
        product.stock = 10
        product.categoryId = category.id
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = Date()
        product.imageData = Data([1, 2, 3])
        return product
    }

    @discardableResult
    private func makeChange(for product: CDProductEntity, in event: CDEventEntity) -> CDInventoryChangeEntity {
        let change = CDInventoryChangeEntity(context: context)
        change.id = UUID()
        change.productId = product.id
        change.eventId = event.id
        change.change = 10
        change.reason = InventoryChangeReason.purchase.rawValue
        change.timestamp = Date()
        return change
    }

    @discardableResult
    private func makeTransaction(
        in event: CDEventEntity, selling product: CDProductEntity, category: CDCategoryEntity,
        at date: Date = Date()
    ) -> CDTransactionEntity {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(value: 100)
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = date
        transaction.items = [.mock(productId: product.id, categoryId: category.id, quantity: 1)]
        return transaction
    }

    private func makeVoid(for transaction: CDTransactionEntity) -> CDTransactionVoidEntity {
        let void = CDTransactionVoidEntity(context: context)
        void.id = UUID()
        void.transactionId = transaction.id
        void.eventId = transaction.eventId
        void.voidedAt = Date()
        void.reason = VoidReason.other.rawValue
        void.restocked = false
        return void
    }

    private func count<T: NSManagedObject>(_ type: T.Type) throws -> Int {
        try context.count(for: NSFetchRequest<T>(entityName: String(describing: type)))
    }

    // MARK: - 刪場次（依 eventId 找底下的類別與商品）

    func testSoftDeleteEventMarksChildrenByEventId() throws {
        let event = try makeEvent()
        let other = try makeEvent(title: "別的場次")
        let category = CDCategoryEntity(context: context)
        category.id = UUID(); category.name = "飲料"; category.eventId = event.id
        let product = CDProductEntity(context: context)
        product.id = UUID(); product.eventId = event.id; product.categoryId = category.id
        product.name = "紅茶"; product.price = 30; product.createdAt = now
        let otherCategory = CDCategoryEntity(context: context)
        otherCategory.id = UUID(); otherCategory.name = "甜點"; otherCategory.eventId = other.id

        XCTAssertTrue(SoftDeleteOps.deleteEvent(event.id, now: now, in: context))

        XCTAssertEqual(category.deletedAt, now)
        XCTAssertTrue(category.deletedWithEvent)
        XCTAssertEqual(product.deletedAt, now)
        XCTAssertTrue(product.deletedWithEvent)
        XCTAssertNil(otherCategory.deletedAt, "別的場次的類別不動")
    }

    // MARK: - 商品換類別後，刪除與複製都跟著目前的 categoryId

    func testProductMovedToAnotherCategoryFollowsNewCategory() throws {
        let event = try makeEvent()
        let oldCategory = makeCategory(name: "甜點", in: event, sortOrder: 0)
        let newCategory = makeCategory(name: "飲料", in: event, sortOrder: 1)
        let product = makeProduct(name: "抹茶", in: oldCategory, event: event)
        try context.save()

        var moved = product.toModel()
        moved.categoryId = newCategory.id
        XCTAssertEqual(productRepository.updateProduct(product.id, productModel: moved), .updated)

        let remaining = eventRepository.fetchCategories(forEventId: event.id).filter { $0.id != oldCategory.id }
        XCTAssertTrue(eventRepository.updateEvent(event.toModel(), categories: remaining, now: now))
        XCTAssertEqual(oldCategory.deletedAt, now, "舊類別刪除")
        XCTAssertNil(product.deletedAt, "商品已移到新類別，不跟著舊類別刪除")

        let copy = try XCTUnwrap(EventDuplicator(container: container).duplicate(
            originalEventId: event.id, newTitle: "複製", newStartDate: Date(),
            newEndDate: nil, newDateType: .single
        ))
        let copiedCategories = eventRepository.fetchCategories(forEventId: copy.id)
        XCTAssertEqual(copiedCategories.map(\.name), ["飲料"])
        let copiedProduct = try XCTUnwrap(productRepository.fetchProducts(forEventId: copy.id).first { $0.name == "抹茶" })
        XCTAssertEqual(copiedProduct.categoryId, copiedCategories.first?.id, "複製後放在新類別的副本底下")
    }

    // MARK: - 刪商品

    func testDeleteProductKeepsInventoryChanges() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeChange(for: product, in: event)
        makeChange(for: product, in: event)
        try context.save()

        let result = productRepository.deleteProduct(product.id, now: now)

        guard case .deleted = result else { return XCTFail("應刪除成功，實際為 \(result)") }
        XCTAssertEqual(product.deletedAt, now)
        XCTAssertNil(product.imageData, "單獨刪除商品立刻清圖")
        XCTAssertEqual(try count(CDInventoryChangeEntity.self), 2, "庫存異動永遠不刪")
    }

    func testProductWithTransactionStillCannotBeDeleted() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeTransaction(in: event, selling: product, category: category)
        try context.save()

        let result = productRepository.deleteProduct(product.id, now: now)

        guard case .failed = result else { return XCTFail("有交易的商品應回傳 .failed，實際為 \(result)") }
        XCTAssertNil(product.deletedAt)
        XCTAssertFalse(product.isDisabled, "守衛不可以偷偷改成停用")
        XCTAssertNotNil(product.imageData)
    }

    // MARK: - 刪類別

    func testDeleteCategorySoftDeletesItsProducts() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeChange(for: product, in: event)
        let otherCategory = makeCategory(name: "別的類別", in: event, sortOrder: 1)
        try context.save()

        let categories = eventRepository.fetchCategories(forEventId: event.id).filter { $0.id != category.id }
        XCTAssertTrue(eventRepository.updateEvent(event.toModel(), categories: categories))
        XCTAssertNotNil(category.deletedAt)
        XCTAssertFalse(category.deletedWithEvent)
        XCTAssertNotNil(product.deletedAt)
        XCTAssertFalse(product.deletedWithEvent)
        XCTAssertNil(otherCategory.deletedAt)
        XCTAssertEqual(try count(CDInventoryChangeEntity.self), 1, "移除類別不刪庫存異動")
        XCTAssertEqual(try count(CDCategoryEntity.self), 2, "類別只是標記，沒有從資料庫移除")
    }

    // MARK: - 刪場次

    func testDeleteEventMarksChildrenDeletedWithEvent() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        let earlierDeleted = makeProduct(name: "先刪的", in: category, event: event)
        let earlier = Date(timeIntervalSince1970: 1_700_000_000)
        earlierDeleted.deletedAt = earlier
        let earlierCategory = makeCategory(name: "先刪的類別", in: event, sortOrder: 1)
        earlierCategory.deletedAt = earlier
        try context.save()

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))
        XCTAssertEqual(event.deletedAt, now)
        XCTAssertEqual(category.deletedAt, now)
        XCTAssertTrue(category.deletedWithEvent)
        XCTAssertEqual(product.deletedAt, now)
        XCTAssertTrue(product.deletedWithEvent)
        XCTAssertEqual(earlierDeleted.deletedAt, earlier, "先前已單獨刪除的商品時間不變")
        XCTAssertFalse(earlierDeleted.deletedWithEvent)
        XCTAssertEqual(earlierCategory.deletedAt, earlier)
        XCTAssertFalse(earlierCategory.deletedWithEvent)
    }

    func testDeleteEventWithProductsAndInventoryChangesKeepsAllChanges() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(name: "A", in: category, event: event)
        let b = makeProduct(name: "B", in: category, event: event)
        makeChange(for: a, in: event)
        makeChange(for: a, in: event)
        makeChange(for: b, in: event)
        try context.save()

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))
        XCTAssertEqual(try count(CDInventoryChangeEntity.self), 3)
        XCTAssertEqual(try count(CDProductEntity.self), 2)
        XCTAssertEqual(try count(CDCategoryEntity.self), 1)
        XCTAssertEqual(try count(CDEventEntity.self), 1)
    }

    func testDeleteEventWithTransactionsIsAllowedAndKeepsLedger() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        let transaction = makeTransaction(in: event, selling: product, category: category)
        _ = makeVoid(for: transaction)
        makeChange(for: product, in: event)
        try context.save()

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))
        XCTAssertEqual(event.deletedAt, now)
        XCTAssertEqual(try count(CDTransactionEntity.self), 1)
        XCTAssertEqual(try count(CDTransactionVoidEntity.self), 1)
        XCTAssertEqual(try count(CDInventoryChangeEntity.self), 1)
        XCTAssertEqual(transaction.eventId, event.id, "交易仍記著場次，復原後會回來")
    }

    func testDeleteEventKeepsProductImages() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        try context.save()

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))
        XCTAssertNotNil(product.imageData, "跟著場次刪除的圖片保留 30 天")
    }

    func testDeletingAlreadyDeletedEventKeepsOriginalDeletedAt() throws {
        let event = try makeEvent()
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))
        let later = now.addingTimeInterval(10 * 86400)

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: later))
        XCTAssertEqual(event.deletedAt, now, "重複刪除不重新起算 30 天")
    }

    func testStaleEventModelDoesNotDuplicateDeletedCategory() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        try context.save()
        let stale = event.toModel()
        let staleCategories = eventRepository.fetchCategories(forEventId: event.id)
        category.deletedAt = now
        try context.save()

        XCTAssertTrue(eventRepository.updateEvent(stale, categories: staleCategories))
        XCTAssertEqual(try count(CDCategoryEntity.self), 1, "不可為已刪除的類別再建同 id 的新類別")
        XCTAssertNotNil(category.deletedAt)
    }

    func testAddProductRefusedForDeletedCategory() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        category.deletedAt = now
        try context.save()

        let added = productRepository.addProduct(to: category.id, productModel: .mock(eventId: event.id, categoryId: category.id))

        XCTAssertFalse(added)
        XCTAssertEqual(try count(CDProductEntity.self), 0)
    }

    // MARK: - 讀取排除已刪除

    func testDeletedItemsHiddenFromReads() throws {
        let kept = try makeEvent(title: "留著")
        let keptCategory = makeCategory(name: "留著的類別", in: kept)
        let keptProduct = makeProduct(name: "留著的商品", in: keptCategory, event: kept)
        let deletedProduct = makeProduct(name: "刪掉的商品", in: keptCategory, event: kept)
        let deletedCategory = makeCategory(name: "刪掉的類別", in: kept, sortOrder: 1)
        let gone = try makeEvent(title: "刪掉的場次")
        try context.save()

        deletedProduct.deletedAt = now
        deletedCategory.deletedAt = now
        gone.deletedAt = now
        try context.save()

        eventRepository.fetchEvents()
        XCTAssertEqual(eventRepository.events.map(\.id), [kept.id])
        XCTAssertNil(eventRepository.fetchEvent(by: gone.id))
        XCTAssertEqual(eventRepository.fetchCategories(forEventId: kept.id).map(\.id), [keptCategory.id], "類別不含已刪除")
        XCTAssertEqual(productRepository.fetchProducts(forEventId: kept.id).map(\.id), [keptProduct.id])
    }

    // MARK: - 同名檢查

    @MainActor
    func testSameNameAllowedAfterProductDeleted() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let matcha = makeProduct(name: "抹茶", in: category, event: event)
        try context.save()

        let dataSource = EventDataSource.attached(event.toModel(), container: container)
        func openForm() -> AddNewProductViewModel {
            let viewModel = AddNewProductViewModel(event: dataSource.event, categories: dataSource.categories,
                                                   products: dataSource.products,
                                                   transactionIndex: dataSource.transactionIndex)
            viewModel.name = "抹茶"
            return viewModel
        }
        XCTAssertTrue(openForm().checkDuplicateName(), "刪除前同名會被偵測到")

        _ = productRepository.deleteProduct(matcha.id, now: now)
        dataSource.reload()

        XCTAssertFalse(openForm().checkDuplicateName(), "已刪除的商品不佔用名稱")
    }

    // MARK: - 複製場次

    func testDuplicateEventSkipsDeletedItems() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(name: "留著", in: category, event: event)
        let deletedProduct = makeProduct(name: "刪掉", in: category, event: event)
        let deletedCategory = makeCategory(name: "刪掉的類別", in: event, sortOrder: 1)
        makeProduct(name: "刪掉類別的商品", in: deletedCategory, event: event)
        try context.save()
        deletedProduct.deletedAt = now
        deletedCategory.deletedAt = now
        for p in try context.fetchProductEntities(forCategoryId: deletedCategory.id) { p.deletedAt = now }
        try context.save()

        let copy = try XCTUnwrap(EventDuplicator(container: container).duplicate(
            originalEventId: event.id, newTitle: "複製", newStartDate: Date(),
            newEndDate: nil, newDateType: .single
        ))

        let copiedCategories = eventRepository.fetchCategories(forEventId: copy.id)
        XCTAssertEqual(copiedCategories.count, 1)
        XCTAssertEqual(productRepository.fetchProducts(forEventId: copy.id).map(\.name), [product.name])
        XCTAssertEqual(productRepository.fetchProducts(forEventId: copy.id).map(\.categoryId), copiedCategories.map(\.id))
    }

    func testDuplicateEventCopiesBundlesWithNewIdsAndRemappedProductIds() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(name: "大福", in: category, event: event)
        let b = makeProduct(name: "抹茶", in: category, event: event)
        var teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a.id, b.id])
        teaSet.imageData = Data([7, 8])
        teaSet.sortOrder = 1
        let combo = BundleModel.comboMock(name: "任選", count: 2, productIds: [a.id, b.id])
        let removed = BundleModel.fixedMock(name: "已刪除", productIds: [a.id, b.id])
        event.insertBundles([teaSet, combo, removed])
        try context.save()
        XCTAssertTrue(BundleRepository(container: container).softDelete(removed.id, now: now))

        let copy = try XCTUnwrap(EventDuplicator(container: container).duplicate(
            originalEventId: event.id, newTitle: "複製", newStartDate: Date(),
            newEndDate: nil, newDateType: .single
        ))

        let newProducts = Dictionary(uniqueKeysWithValues:
            productRepository.fetchProducts(forEventId: copy.id).map { ($0.name, $0.id) })
        let copied = BundleRepository(container: container).fetchBundles(forEventId: copy.id, includeDeleted: true)
        XCTAssertEqual(copied.map(\.name), ["任選", "下午茶套餐"], "已刪除的不複製，順序照 sortOrder")
        XCTAssertTrue(Set(copied.map(\.id)).isDisjoint(with: [teaSet.id, combo.id, removed.id]), "換新 id")
        for bundle in copied {
            XCTAssertEqual(bundle.productIds, [newProducts["大福"], newProducts["抹茶"]].compactMap { $0 },
                           "成員換成新商品 id")
            XCTAssertNil(bundle.deletedAt)
        }
        XCTAssertEqual(copied.last?.imageData, Data([7, 8]), "照片一起帶過去")
        XCTAssertEqual(copied.last?.mode, .fixed)
        XCTAssertEqual(copied.first?.mode, .chooseAny(count: 2))
        XCTAssertEqual(try event.storedBundles().count, 2, "原場次不動")
    }

    // MARK: - 刪場次／復原場次：套餐跟著

    func testDeletingEventSoftDeletesBundles() throws {
        let kept = BundleModel.fixedMock(name: "跟著場次")
        let earlier = BundleModel.fixedMock(name: "先單獨刪掉")
        let event = try makeEvent(bundles: [kept, earlier])
        let other = try makeEvent(title: "別的場次", bundles: [BundleModel.fixedMock(name: "別人的")])
        try context.save()
        XCTAssertTrue(BundleRepository(container: container).softDelete(earlier.id, now: now.addingTimeInterval(-60)))

        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))

        let stored = Dictionary(uniqueKeysWithValues:
            try event.storedBundles(includeDeleted: true).map { ($0.name, $0) })
        XCTAssertEqual(stored["跟著場次"]?.deletedAt, now)
        let keptEntity = try XCTUnwrap(try context.fetchBundleEntities(forEventId: event.id, includeDeleted: true)
            .first { $0.id == kept.id })
        XCTAssertTrue(keptEntity.deletedWithEvent)
        let earlierEntity = try XCTUnwrap(try context.fetchBundleEntities(forEventId: event.id, includeDeleted: true)
            .first { $0.id == earlier.id })
        XCTAssertEqual(earlierEntity.deletedAt, now.addingTimeInterval(-60), "先前單獨刪除的不重標")
        XCTAssertFalse(earlierEntity.deletedWithEvent)
        XCTAssertEqual(try other.storedBundles().count, 1, "別的場次不動")
    }

    func testRestoringEventRestoresBundlesDeletedWithEvent() throws {
        let kept = BundleModel.fixedMock(name: "跟著場次")
        let earlier = BundleModel.fixedMock(name: "先單獨刪掉")
        let event = try makeEvent(bundles: [kept, earlier])
        try context.save()
        XCTAssertTrue(BundleRepository(container: container).softDelete(earlier.id, now: now.addingTimeInterval(-60)))
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now))

        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        XCTAssertEqual(try event.storedBundles().map(\.id), [kept.id], "只救回跟著場次刪除的")
        let keptEntity = try XCTUnwrap(try context.fetchBundleEntities(forEventId: event.id).first)
        XCTAssertFalse(keptEntity.deletedWithEvent)
        let earlierEntity = try XCTUnwrap(try context.fetchBundleEntities(forEventId: event.id, includeDeleted: true)
            .first { $0.id == earlier.id })
        XCTAssertNotNil(earlierEntity.deletedAt, "單獨刪除的維持刪除")
    }

    // MARK: - 守衛略過已刪除的商品

    func testGuardsIgnoreDeletedProductsAndBundles() throws {
        // 類別內只剩一個已刪除的商品，且該商品曾被套餐引用：不該擋住類別刪除
        let deletedId = UUID()
        let bundle = BundleModel.fixedMock(name: "雙拼套餐", price: 150, productIds: [deletedId, UUID()])
        let event = try makeEvent(bundles: [bundle])
        let category = makeCategory(in: event)
        let ghost = makeProduct(in: category, event: event)
        ghost.id = deletedId
        ghost.deletedAt = now
        try context.save()

        XCTAssertTrue(eventRepository.updateEvent(event.toModel(), categories: []))
        XCTAssertNotNil(category.deletedAt, "已刪除的商品不擋類別刪除")
    }

    func testGuardsIgnoreDeletedBundles() throws {
        // 兩個真實商品（100 + 100）、套餐價 150：任一商品降到 10 → 上限 110 < 150，會違反
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let a = makeProduct(name: "A", in: category, event: event)
        let b = makeProduct(name: "B", in: category, event: event)
        let bundle = BundleModel.fixedMock(name: "雙拼套餐", price: 150, productIds: [a.id, b.id])
        event.insertBundles([bundle])
        try context.save()

        // 改價：套餐未刪除時必須拒絕（證明守衛真的在作用）
        var cheaper = a.toModel()
        cheaper.price = 10
        XCTAssertEqual(
            productRepository.updateProduct(a.id, productModel: cheaper),
            .failed(String.localized("productPriceBreaksBundles \("雙拼套餐")")),
            "未刪除的套餐會擋改價"
        )
        XCTAssertEqual(a.price.decimalValue, 100)

        // 套餐刪除後：改價放行；刪商品、移除類別都放行
        try event.removeAllBundles()
        try context.save()

        XCTAssertEqual(productRepository.updateProduct(a.id, productModel: cheaper), .updated)
        XCTAssertEqual(a.price.decimalValue, 10)
        if case .failed = productRepository.deleteProduct(a.id) { XCTFail("已刪除的套餐不該擋刪商品") }
        XCTAssertNotNil(a.deletedAt)
        XCTAssertTrue(eventRepository.updateEvent(event.toModel(), categories: []))
        XCTAssertNotNil(category.deletedAt, "已刪除的套餐不該擋類別移除")
        XCTAssertTrue((try event.storedBundles()).isEmpty)
    }

    // MARK: - 套餐／組合連帶處理（不存檔）

    func testApplyBundleImpactMarksBundlesWithoutSaving() throws {
        let a = UUID(), b = UUID(), c = UUID()
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a, b])
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b, c])
        let tooFew = BundleModel.comboMock(name: "雙拼", count: 2, productIds: [a, b])
        let event = try makeEvent(bundles: [teaSet, combo, tooFew])
        try context.save()
        let impact = BundleDeletionImpact.impact(
            ofDeleting: [a], bundles: (try event.storedBundles()), activeProductIds: [a, b, c]
        )

        XCTAssertTrue(SoftDeleteOps.applyBundleImpact(impact, now: now, in: context))

        XCTAssertTrue(context.hasChanges, "ops 不存檔")
        let stored = Dictionary(uniqueKeysWithValues: (try event.storedBundles()).map { ($0.id, $0) })
        XCTAssertEqual(stored.count, 1, "一併刪除的軟刪除")
        XCTAssertEqual(stored[combo.id]?.productIds, [b, c])
        let deleted = try event.storedBundles(includeDeleted: true).filter { $0.deletedAt != nil }
        XCTAssertEqual(Set(deleted.map(\.id)), [teaSet.id, tooFew.id])
        XCTAssertTrue(deleted.allSatisfy { $0.deletedAt == now })
    }
}
