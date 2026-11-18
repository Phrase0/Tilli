//
//  RecentlyDeletedTests.swift
//  TilliTests
//
//  最近刪除：列表範圍、復原規則、超過 30 天清圖片。
//

import XCTest
import CoreData
import UIKit
@testable import Tilli

final class RecentlyDeletedTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventRepository: EventRepository!
    private var context: NSManagedObjectContext { container.viewContext }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86400
    private var bundleIds: [UUID] = []

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        eventRepository = EventRepository(container: container)
    }

    override func tearDown() {
        bundleIds.forEach { BundleImageStore.delete(for: $0) }
        bundleIds = []
        eventRepository = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private func makeEvent(title: String = "場次", bundles: [BundleModel] = []) throws -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        event.bundlesData = try JSONEncoder().encode(bundles)
        return event
    }

    private func makeCategory(in event: CDEventEntity, name: String = "類別") -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.createdAt = Date()
        category.isDisabled = false
        category.sortOrder = 0
        category.event = event
        return category
    }

    @discardableResult
    private func makeProduct(in category: CDCategoryEntity, event: CDEventEntity, name: String = "商品",
                             disabled: Bool = false) -> CDProductEntity {
        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = name
        product.price = NSDecimalNumber(value: 100)
        product.stock = 0
        product.sortOrder = 0
        product.categoryId = category.id
        product.isDisabled = disabled
        product.createdAt = Date()
        product.imageData = Data([1, 2, 3])
        product.category = category
        return product
    }

    @discardableResult
    private func makeTransaction(in event: CDEventEntity, selling product: CDProductEntity,
                                 category: CDCategoryEntity) -> CDTransactionEntity {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(value: 100)
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date()
        transaction.items = [.mock(productId: product.id, categoryId: category.id, quantity: 1)]
        transaction.event = event
        return transaction
    }

    private func solidImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    // MARK: - 列表

    func testListsOnlyEventsDeletedWithin30DaysNewestFirst() throws {
        let older = try makeEvent(title: "舊")
        let newer = try makeEvent(title: "新")
        let expired = try makeEvent(title: "過期")
        _ = try makeEvent(title: "沒刪")
        older.deletedAt = now.addingTimeInterval(-20 * day)
        newer.deletedAt = now.addingTimeInterval(-2 * day)
        expired.deletedAt = now.addingTimeInterval(-31 * day)
        try context.save()

        XCTAssertEqual(eventRepository.fetchRecentlyDeletedEvents(now: now).map(\.title), ["新", "舊"])
    }

    func testRestoreWaitsForConfirmation() throws {
        let event = try makeEvent(title: "花博")
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        let row = try XCTUnwrap(viewModel.rows.first)

        viewModel.requestRestore(row)
        XCTAssertEqual(viewModel.pendingAction, .restore(ids: [row.id], title: String.localized("recentlyDeletedRestoreConfirmTitle \("花博")")))
        XCTAssertNotNil(event.deletedAt, "按「復原」只跳確認，還沒復原")

        viewModel.confirmPendingAction(using: eventRepository, now: now)
        XCTAssertNil(viewModel.pendingAction)
        XCTAssertNil(event.deletedAt)
        XCTAssertTrue(viewModel.rows.isEmpty)
    }

    // MARK: - 編輯模式：全部／選取的復原與永久刪除

    private func makeDeletedEvents(_ titles: [String]) throws -> [CDEventEntity] {
        let events = try titles.map { try makeEvent(title: $0) }
        for (index, event) in events.enumerated() {
            event.deletedAt = now.addingTimeInterval(-Double(index + 1) * day)
        }
        try context.save()
        return events
    }

    func testBottomButtonsTargetAllWhenNothingSelected() throws {
        let events = try makeDeletedEvents(["一", "二"])
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        viewModel.toggleEditing()
        XCTAssertFalse(viewModel.hasSelection)

        viewModel.requestRestoreTargets()
        guard case let .restore(ids, _) = viewModel.pendingAction else { return XCTFail("應該是復原") }
        XCTAssertEqual(Set(ids), Set(events.map(\.id)))

        viewModel.confirmPendingAction(using: eventRepository, now: now)
        XCTAssertTrue(events.allSatisfy { $0.deletedAt == nil })
        XCTAssertTrue(viewModel.rows.isEmpty)
        XCTAssertFalse(viewModel.isEditing, "清單空了就離開編輯模式")
    }

    func testBottomButtonsTargetOnlySelectedRows() throws {
        let events = try makeDeletedEvents(["一", "二"])
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        viewModel.toggleEditing()
        viewModel.toggleSelection(events[0].id)
        XCTAssertTrue(viewModel.hasSelection)

        viewModel.requestDeleteTargets()
        XCTAssertEqual(viewModel.pendingAction,
                       .delete(ids: [events[0].id], title: String.localized("recentlyDeletedDeleteConfirmTitle \("一")")))
        XCTAssertNil(events[0].purgedAt, "只跳確認，還沒刪除")

        viewModel.confirmPendingAction(using: eventRepository, now: now)
        XCTAssertEqual(events[0].purgedAt, now)
        XCTAssertNil(events[1].purgedAt)
        XCTAssertEqual(viewModel.rows.map(\.title), ["二"])
        XCTAssertFalse(viewModel.hasSelection)
    }

    func testPermanentDeleteHidesEventClearsImagesAndKeepsTombstone() throws {
        let photoBundle = BundleModel.fixedMock(name: "套餐", price: 90, productIds: [])
        bundleIds.append(photoBundle.id)
        let event = try makeEvent(title: "花博", bundles: [photoBundle])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        let productUpdatedAt = now.addingTimeInterval(-5 * day)
        product.updatedAt = productUpdatedAt
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        XCTAssertTrue(BundleImageStore.save(solidImage(), for: photoBundle.id))
        XCTAssertNotNil(BundleImageStore.load(for: photoBundle.id))

        XCTAssertTrue(eventRepository.permanentlyDeleteEvents([event.id], now: now))

        XCTAssertEqual(event.purgedAt, now)
        XCTAssertEqual(event.updatedAt, now)
        XCTAssertNotNil(event.deletedAt, "tombstone 保留")
        XCTAssertNil(product.imageData)
        XCTAssertEqual(product.updatedAt, productUpdatedAt, "清圖片不更新商品 updatedAt")
        XCTAssertNil(BundleImageStore.load(for: photoBundle.id))
        XCTAssertTrue(eventRepository.fetchRecentlyDeletedEvents(now: now).isEmpty)
    }

    func testPermanentlyDeletedEventCannotBeRestored() throws {
        let event = try makeEvent(title: "花博")
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        XCTAssertTrue(eventRepository.permanentlyDeleteEvents([event.id], now: now))

        XCTAssertFalse(eventRepository.restoreEvent(event.id, now: now))
        XCTAssertFalse(eventRepository.restoreEvents([event.id], now: now))
        XCTAssertNotNil(event.deletedAt)
    }

    func testRestoreEventsIsAllOrNothing() throws {
        let events = try makeDeletedEvents(["一"])
        let alive = try makeEvent(title: "沒刪")
        try context.save()

        XCTAssertFalse(eventRepository.restoreEvents([events[0].id, alive.id], now: now))
        XCTAssertNotNil(events[0].deletedAt, "其中一個不能復原 → 全部撤回")
    }

    func testEventDeleted31DaysAgoNotListedButTombstoneRemains() throws {
        let event = try makeEvent()
        event.deletedAt = now.addingTimeInterval(-31 * day)
        try context.save()

        XCTAssertTrue(eventRepository.fetchRecentlyDeletedEvents(now: now).isEmpty)
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        XCTAssertEqual(try context.fetch(request).count, 1)
    }

    func testDaysRemaining() {
        XCTAssertEqual(RecentlyDeleted.daysRemaining(deletedAt: now.addingTimeInterval(-10 * day), now: now), 20)
        XCTAssertEqual(RecentlyDeleted.daysRemaining(deletedAt: now, now: now), 30)
        XCTAssertEqual(RecentlyDeleted.daysRemaining(deletedAt: now.addingTimeInterval(-40 * day), now: now), 0)
    }

    // MARK: - 復原

    func testRestoreBringsBackChildrenDeletedWithEvent() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertNil(event.deletedAt)
        XCTAssertNil(category.deletedAt)
        XCTAssertNil(product.deletedAt)
        XCTAssertFalse(category.deletedWithEvent)
        XCTAssertFalse(product.deletedWithEvent)
        XCTAssertEqual(product.updatedAt, now)
        XCTAssertEqual(event.updatedAt, now)
        XCTAssertEqual(eventRepository.events.map(\.id), [event.id])
    }

    func testRestoreKeepsPreviouslyDeletedProductWithoutTransactions() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let gone = makeProduct(in: category, event: event, name: "先刪")
        let earlier = now.addingTimeInterval(-50 * day)
        gone.deletedAt = earlier
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertEqual(gone.deletedAt, earlier, "先前單獨刪除且沒交易的維持刪除")
        XCTAssertNil(category.deletedAt)
    }

    func testRestoreBringsBackPreviouslyDeletedProductThatHasTransactions() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let sold = makeProduct(in: category, event: event, name: "賣過")
        makeTransaction(in: event, selling: sold, category: category)
        let earlier = now.addingTimeInterval(-50 * day)
        sold.deletedAt = earlier
        category.deletedAt = earlier
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertNil(sold.deletedAt)
        XCTAssertNil(category.deletedAt, "有交易的商品所屬的已刪除類別一併救回")
        XCTAssertFalse(sold.deletedWithEvent)
        XCTAssertEqual(sold.updatedAt, now)
    }

    func testRestoreKeepsDisabledState() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let disabled = makeProduct(in: category, event: event, name: "下架", disabled: true)
        let enabled = makeProduct(in: category, event: event, name: "上架", disabled: false)
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertTrue(disabled.isDisabled)
        XCTAssertFalse(enabled.isDisabled)
    }

    func testRestoreRecomputesStockOfRevivedProducts() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        product.stock = 0
        for (amount, reason) in [(10, InventoryChangeReason.purchase), (-3, .salesOut)] {
            let change = CDInventoryChangeEntity(context: context)
            change.id = UUID()
            change.productId = product.id
            change.eventId = event.id
            change.change = Int32(amount)
            change.reason = reason.rawValue
            change.timestamp = Date()
            change.event = event
            change.product = product
        }
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertEqual(product.stock, 7)
    }

    func testRestoreDoesNotUndeleteBundlesOrDiscounts() throws {
        var bundle = BundleModel.fixedMock(name: "已刪套餐", price: 100, productIds: [UUID()])
        bundle.deletedAt = now.addingTimeInterval(-60 * day)
        var discount = DiscountModel.percentage(10)
        discount.deletedAt = now.addingTimeInterval(-60 * day)
        let event = try makeEvent(bundles: [bundle])
        event.discountsData = try JSONEncoder().encode([discount])
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        XCTAssertEqual(event.storedBundles.first?.deletedAt, bundle.deletedAt)
        XCTAssertEqual(event.storedDiscounts.first?.deletedAt, discount.deletedAt)
    }

    func testRestoreDoesNothingForNonDeletedEvent() throws {
        let event = try makeEvent()
        try context.save()
        XCTAssertFalse(eventRepository.restoreEvent(event.id, now: now))
    }

    func testRestoredEventTransactionsCountInReports() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeTransaction(in: event, selling: product, category: category)
        try context.save()
        let repository = TransactionRepository(container: container)
        let before = repository.effectiveSummary(forEventId: event.id)
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day))

        XCTAssertTrue(eventRepository.restoreEvent(event.id, now: now))

        let after = repository.effectiveSummary(forEventId: event.id)
        XCTAssertEqual(after.count, before.count)
        XCTAssertEqual(after.total, before.total)
        XCTAssertEqual(after.count, 1)
    }

    // MARK: - 清圖片

    private func makeDeletedEventWithImages(daysAgo: Int) throws -> (CDProductEntity, UUID) {
        let bundle = BundleModel.fixedMock(name: "套餐", price: 100, productIds: [UUID()])
        var deleted = BundleModel.fixedMock(name: "已刪套餐", price: 100, productIds: [UUID()])
        deleted.deletedAt = now
        bundleIds = [bundle.id, deleted.id]
        let event = try makeEvent(bundles: [bundle, deleted])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        XCTAssertTrue(BundleImageStore.save(solidImage(), for: bundle.id))
        XCTAssertTrue(BundleImageStore.save(solidImage(), for: deleted.id))
        try context.save()
        eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-TimeInterval(daysAgo) * day))
        return (product, bundle.id)
    }

    func testPurgeClearsImagesAfter30Days() throws {
        let (product, _) = try makeDeletedEventWithImages(daysAgo: 31)

        eventRepository.purgeExpiredDeletedImages(now: now)
        eventRepository.purgeExpiredDeletedImages(now: now)

        XCTAssertNil(product.imageData)
        for id in bundleIds { XCTAssertNil(BundleImageStore.data(for: id), "套餐（含已刪除）照片檔都清掉") }
    }

    func testPurgeKeepsImagesWithin30Days() throws {
        let (product, _) = try makeDeletedEventWithImages(daysAgo: 29)

        eventRepository.purgeExpiredDeletedImages(now: now)

        XCTAssertNotNil(product.imageData)
        for id in bundleIds { XCTAssertNotNil(BundleImageStore.data(for: id)) }
    }

    func testPurgeIgnoresNonDeletedEvents() throws {
        let bundle = BundleModel.fixedMock(name: "套餐", price: 100, productIds: [UUID()])
        bundleIds = [bundle.id]
        let event = try makeEvent(bundles: [bundle])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        XCTAssertTrue(BundleImageStore.save(solidImage(), for: bundle.id))
        try context.save()

        eventRepository.purgeExpiredDeletedImages(now: now.addingTimeInterval(100 * day))

        XCTAssertNotNil(product.imageData)
        XCTAssertNotNil(BundleImageStore.data(for: bundle.id))
    }
}
