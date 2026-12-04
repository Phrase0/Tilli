//
//  EventsViewModelLoadTests.swift
//  TilliTests
//
//  場次頁：`load()` 從 Repository 讀場次並算好交易摘要（排除作廢）；
//  別的 Repository 改過的場次資料，下一次 `load()` 就讀得到。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class EventsViewModelLoadTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventId: UUID!
    private var productId: UUID!

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
        try seed()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    /// 一個場次：一個商品（被套餐使用）、兩筆交易（100 元有效、250 元作廢）
    private func seed() throws {
        let context = container.viewContext

        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        eventId = event.id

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
        product.categoryId = category.id
        productId = product.id

        event.insertBundles([
            BundleModel.fixedMock(name: "大福套餐", price: 90, productIds: [product.id]),
        ])

        func addTransaction(id: UUID, price: Decimal) {
            let items = [SummaryItemModel.mock(productId: UUID(), name: "其他商品", price: price,
                                               categoryId: category.id, category: "甜點")]
            let entity = CDTransactionEntity(context: context)
            entity.id = id
            entity.eventId = event.id
            entity.eventTitle = event.title
            entity.currency = "TWD"
            entity.totalAmount = NSDecimalNumber(decimal: items.subtotal)
            entity.paymentMethod = PaymentMethod.cash.rawValue
            entity.timestamp = Date()
            entity.items = RevenueAllocator.allocate(items, discounts: [], currency: "TWD")
            entity.appliedDiscounts = []
            entity.eventId = event.id
        }

        let voidedTransactionId = UUID()
        addTransaction(id: UUID(), price: 100)
        addTransaction(id: voidedTransactionId, price: 250)

        let void = CDTransactionVoidEntity(context: context)
        void.id = UUID()
        void.transactionId = voidedTransactionId
        void.eventId = event.id
        void.voidedAt = Date()
        void.reason = VoidReason.other.rawValue
        void.restocked = false

        try context.save()
    }

    private func makeViewModel() -> EventsViewModel {
        let viewModel = EventsViewModel()
        viewModel.updateDataManagers(
            eventRepository: EventRepository(container: container),
            eventDuplicator: EventDuplicator(container: container),
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            qrCodeRepository: QRCodeRepository(container: container)
        )
        return viewModel
    }

    func testLoadComputesSummariesExcludingVoids() throws {
        let viewModel = makeViewModel()
        viewModel.load()

        let event = try XCTUnwrap(viewModel.events.first { $0.id == eventId })
        XCTAssertEqual(viewModel.summary(for: event), EventSummary(count: 1, total: 100))
    }

    func testLoadPicksUpChangesWrittenByOtherRepositories() throws {
        let viewModel = makeViewModel()
        viewModel.load()
        let original = try XCTUnwrap(viewModel.events.first { $0.id == eventId })

        // 另一個 Repository 實例（例如設定頁）改了場次名稱
        let other = EventRepository(container: container)
        var renamed = original
        renamed.title = "改名後"
        XCTAssertTrue(other.updateEvent(renamed, categories: other.fetchCategories(forEventId: eventId)))

        viewModel.load()
        XCTAssertEqual(viewModel.events.first { $0.id == eventId }?.title, "改名後")
    }

    func testReloadsWhenLocalDataDidChange() throws {
        let viewModel = makeViewModel()
        viewModel.load()
        XCTAssertEqual(viewModel.events.count, 1)

        // 匯入寫進另一個場次後發送 localDataDidChange：場次列表不必等 onAppear 就更新
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "匯入的場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        try context.save()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)

        let deadline = Date().addingTimeInterval(3)
        while viewModel.events.count != 2, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertEqual(viewModel.events.count, 2)
    }
}
