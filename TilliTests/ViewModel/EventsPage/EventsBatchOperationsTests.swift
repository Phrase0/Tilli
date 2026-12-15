//
//  EventsBatchOperationsTests.swift
//  TilliTests
//
//  場次頁的批次操作：批次刪除同一次存檔（全部成功或全部不刪、每個場次的類別／商品／套餐都跟著標記），
//  `load()` 一次查完所有場次的交易摘要（結果與逐場次查詢相同）；開啟場次設定時類別只讀一次。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class EventsBatchOperationsTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    // MARK: - Fixtures

    /// 一個場次，底下一個類別、一個商品、一個套餐
    @discardableResult
    private func makeEvent(_ title: String) -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue

        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "甜點"
        category.isDisabled = false
        category.sortOrder = 0
        category.eventId = event.id

        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = "大福"
        product.price = 50
        product.stock = 10
        product.categoryId = category.id
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = Date()

        event.insertBundles([BundleModel.fixedMock(name: "套餐", price: 90, productIds: [product.id])])
        return event
    }

    private func addTransaction(to event: CDEventEntity, amount: Decimal, minutesAgo: Double = 0, voided: Bool = false) {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(decimal: amount)
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date().addingTimeInterval(-minutesAgo * 60)
        transaction.items = [.mock(productId: UUID(), price: amount, quantity: 1)]
        transaction.appliedDiscounts = []
        guard voided else { return }
        let void = CDTransactionVoidEntity(context: context)
        void.id = UUID()
        void.transactionId = transaction.id
        void.eventId = event.id
        void.voidedAt = Date()
        void.reason = VoidReason.other.rawValue
        void.restocked = false
    }

    private func makeViewModel() -> EventsViewModel {
        let viewModel = EventsViewModel(defaults: UserDefaults(suiteName: UUID().uuidString)!)
        viewModel.updateDataManagers(
            eventRepository: EventRepository(container: container),
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            qrCodeRepository: QRCodeRepository(container: container)
        )
        viewModel.load()
        return viewModel
    }

    /// 執行 `body` 期間 context 存檔的次數
    private func saveCount(_ body: () -> Void) -> Int {
        var saves = 0
        let token = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextDidSave, object: context, queue: nil
        ) { _ in saves += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        body()
        return saves
    }

    private func entities<T: NSManagedObject>(_ type: T.Type, eventId: UUID) throws -> [T] {
        let request = NSFetchRequest<T>(entityName: String(describing: type))
        request.predicate = NSPredicate(format: "eventId == %@", eventId as CVarArg)
        return try context.fetch(request)
    }

    // MARK: - 批次刪除

    func testDeleteSelectedEventsSavesOnce() throws {
        let events = ["一", "二", "三"].map { makeEvent($0) }
        try context.save()
        let viewModel = makeViewModel()
        viewModel.enterSelectionMode()
        events.forEach { viewModel.toggleSelection(eventId: $0.id) }

        let saves = saveCount { viewModel.deleteSelectedEvents() }

        XCTAssertEqual(saves, 1, "選取的場次在同一次存檔刪除")
        XCTAssertTrue(viewModel.events.isEmpty)
        XCTAssertFalse(viewModel.isSelectionMode)
    }

    func testDeleteSelectedEventsMarksChildrenOfEveryEvent() throws {
        let events = ["一", "二"].map { makeEvent($0) }
        let kept = makeEvent("留著")
        try context.save()
        let viewModel = makeViewModel()
        viewModel.enterSelectionMode()
        events.forEach { viewModel.toggleSelection(eventId: $0.id) }

        viewModel.deleteSelectedEvents()

        for event in events {
            XCTAssertNotNil(event.deletedAt)
            for category in try entities(CDCategoryEntity.self, eventId: event.id) {
                XCTAssertNotNil(category.deletedAt)
                XCTAssertTrue(category.deletedWithEvent)
            }
            for product in try entities(CDProductEntity.self, eventId: event.id) {
                XCTAssertNotNil(product.deletedAt)
                XCTAssertTrue(product.deletedWithEvent)
            }
            let bundles = try entities(CDBundleEntity.self, eventId: event.id)
            XCTAssertFalse(bundles.isEmpty)
            for bundle in bundles {
                XCTAssertNotNil(bundle.deletedAt)
                XCTAssertTrue(bundle.deletedWithEvent)
            }
        }
        XCTAssertNil(kept.deletedAt)
        XCTAssertEqual(viewModel.events.map(\.id), [kept.id])
    }

    func testDeleteSelectedEventsDeletesNothingWhenSaveFails() throws {
        let events = ["一", "二"].map { makeEvent($0) }
        try context.save()
        let viewModel = makeViewModel()
        viewModel.enterSelectionMode()
        events.forEach { viewModel.toggleSelection(eventId: $0.id) }
        // 讓存檔失敗：缺必填欄位、不屬於任何場次的類別
        _ = CDCategoryEntity(context: context)

        viewModel.deleteSelectedEvents()

        for event in events {
            XCTAssertNil(event.deletedAt, "存檔失敗 → 全部撤回")
            for product in try entities(CDProductEntity.self, eventId: event.id) {
                XCTAssertNil(product.deletedAt)
            }
        }
        XCTAssertEqual(Set(viewModel.events.map(\.id)), Set(events.map(\.id)))
    }

    func testDeleteEventsRejectsAllWhenOneEventIsMissing() throws {
        let event = makeEvent("一")
        try context.save()
        let repository = EventRepository(container: container)

        XCTAssertFalse(repository.deleteEvents([event.id, UUID()]))
        XCTAssertNil(event.deletedAt, "找不到其中一個場次 → 全部不刪")
    }

    // MARK: - 交易摘要一次查完

    func testEffectiveSummariesMatchPerEventQueries() throws {
        let first = makeEvent("一")
        let second = makeEvent("二")
        let empty = makeEvent("沒交易")
        addTransaction(to: first, amount: 100, minutesAgo: 3)
        addTransaction(to: first, amount: 250, minutesAgo: 2, voided: true)
        addTransaction(to: first, amount: 33.5, minutesAgo: 1)
        addTransaction(to: second, amount: 70)
        addTransaction(to: second, amount: 80, voided: true)
        try context.save()
        let repository = TransactionRepository(container: container)
        let ids = [first.id, second.id, empty.id]

        let batch = repository.effectiveSummaries(forEventIds: ids)

        for id in ids {
            let single = repository.effectiveSummary(forEventId: id)
            XCTAssertEqual(batch[id]?.count, single.count)
            XCTAssertEqual(batch[id]?.total, single.total)
        }
        XCTAssertEqual(batch[first.id]?.count, 2)
        XCTAssertEqual(batch[first.id]?.total, Decimal(string: "133.5"))
    }

    func testLoadSummariesMatchPerEventQueries() throws {
        let first = makeEvent("一")
        let second = makeEvent("二")
        addTransaction(to: first, amount: 100)
        addTransaction(to: first, amount: 40, voided: true)
        addTransaction(to: second, amount: 60)
        try context.save()

        let viewModel = makeViewModel()
        let repository = TransactionRepository(container: container)
        for event in viewModel.events {
            let single = repository.effectiveSummary(forEventId: event.id)
            XCTAssertEqual(viewModel.summary(for: event), EventSummary(count: single.count, total: single.total))
        }
        XCTAssertEqual(viewModel.events.count, 2)
    }

    // MARK: - 編輯場次

    func testStartEditingLoadsTheEventsCategoriesOnce() throws {
        let event = makeEvent("市集")
        try context.save()
        let viewModel = makeViewModel()

        viewModel.startEditing(event.toModel())
        let loaded = viewModel.editingCategories

        let extra = CDCategoryEntity(context: context)
        extra.id = UUID()
        extra.name = "飲料"
        extra.isDisabled = false
        extra.sortOrder = 1
        extra.eventId = event.id
        try context.save()

        XCTAssertEqual(loaded.map(\.name), ["甜點"])
        XCTAssertEqual(viewModel.editingCategories.map(\.name), ["甜點"], "表單開著時不重查")
    }
}
