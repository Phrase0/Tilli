//
//  RecentlyDeletedTests.swift
//  TilliTests
//
//  最近刪除：列表範圍、復原規則、永久刪除（手動與滿 30 天，在背景硬刪除並清這台的場次紀錄）。
//

import XCTest
import CoreData
import UIKit
@testable import Tilli

@MainActor
final class RecentlyDeletedTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventRepository: EventRepository!
    private var context: NSManagedObjectContext { container.viewContext }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 86400

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        eventRepository = EventRepository(container: container)
    }

    override func tearDown() {
        eventRepository = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private func photoBundle(_ name: String = "套餐") -> BundleModel {
        var bundle = BundleModel.fixedMock(name: name, price: 90, productIds: [UUID()])
        bundle.imageData = Data([1, 2, 3])
        return bundle
    }

    /// 場次所有套餐（含已刪除）的照片
    private func bundlePhotos(of event: CDEventEntity) throws -> [Data?] {
        try event.storedBundles(includeDeleted: true).map(\.imageData)
    }

    private func makeEvent(title: String = "場次", bundles: [BundleModel] = []) throws -> CDEventEntity {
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

    /// 場次底下各種資料（交易、作廢、庫存異動），讓永久刪除有東西可刪
    private func addLedger(to event: CDEventEntity, product: CDProductEntity) {
        let transaction = TransactionModel.mock(eventId: event.id, eventTitle: event.title, totalAmount: 100, timestamp: now)
        _ = CDTransactionEntity.make(from: transaction, in: context)
        _ = CDTransactionVoidEntity.make(from: TransactionVoidModel(id: UUID(), transactionId: transaction.id, eventId: event.id,
                                                                    voidedAt: now, reason: .inputError, note: nil,
                                                                    restocked: false), in: context)
        _ = CDInventoryChangeEntity.make(from: InventoryChangeModel(productId: product.id, change: 5, reason: .salesOut,
                                                                    timestamp: now, eventId: event.id), in: context)
    }

    /// 這個場次在資料庫還剩幾筆資料（場次本身＋同 eventId 的所有 entity）
    private func remainingObjects(of eventId: UUID) throws -> Int {
        try EventPurge.eventObjects(eventId, in: context).count
    }

    private func purgedRecords() throws -> [CDPurgedEventEntity] {
        try context.fetch(CDPurgedEventEntity.fetchRequest())
    }

    private func makeCategory(in event: CDEventEntity, name: String = "類別") -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.isDisabled = false
        category.sortOrder = 0
        category.eventId = event.id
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
        return transaction
    }

    /// 照確認視窗的順序：按下確認時記下動作 → 視窗關閉清空 `pendingAction` → 排好的工作才開始執行
    private func tapConfirm(_ viewModel: RecentlyDeletedViewModel) async throws {
        let action = try XCTUnwrap(viewModel.pendingAction)
        viewModel.pendingAction = nil
        await viewModel.confirm(action, using: eventRepository, now: now)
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

    func testRestoreWaitsForConfirmation() async throws {
        let event = try makeEvent(title: "花博")
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        let row = try XCTUnwrap(viewModel.rows.first)

        viewModel.requestRestore(row)
        XCTAssertEqual(viewModel.pendingAction, .restore(ids: [row.id], title: String.localized("recentlyDeletedRestoreConfirmTitle \("花博")")))
        XCTAssertNotNil(event.deletedAt, "按「復原」只跳確認，還沒復原")

        try await tapConfirm(viewModel)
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

    func testBottomButtonsTargetAllWhenNothingSelected() async throws {
        let events = try makeDeletedEvents(["一", "二"])
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        viewModel.toggleEditing()
        XCTAssertFalse(viewModel.hasSelection)

        viewModel.requestRestoreTargets()
        guard case let .restore(ids, _) = viewModel.pendingAction else { return XCTFail("應該是復原") }
        XCTAssertEqual(Set(ids), Set(events.map(\.id)))

        try await tapConfirm(viewModel)
        XCTAssertTrue(events.allSatisfy { $0.deletedAt == nil })
        XCTAssertTrue(viewModel.rows.isEmpty)
        XCTAssertFalse(viewModel.isEditing, "清單空了就離開編輯模式")
    }

    func testDeleteAllPermanentlyDeletesEveryListedEvent() async throws {
        let events = try makeDeletedEvents(["一", "二"])
        let ids = events.map(\.id)
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        viewModel.toggleEditing()

        viewModel.requestDeleteTargets()
        try await tapConfirm(viewModel)

        for id in ids { XCTAssertEqual(try remainingObjects(of: id), 0) }
        XCTAssertEqual(Set(try purgedRecords().map(\.id)), Set(ids))
        XCTAssertTrue(viewModel.rows.isEmpty)
    }

    func testBottomButtonsTargetOnlySelectedRows() async throws {
        let events = try makeDeletedEvents(["一", "二"])
        let viewModel = RecentlyDeletedViewModel()
        viewModel.load(using: eventRepository, now: now)
        viewModel.toggleEditing()
        viewModel.toggleSelection(events[0].id)
        XCTAssertTrue(viewModel.hasSelection)

        viewModel.requestDeleteTargets()
        XCTAssertEqual(viewModel.pendingAction,
                       .delete(ids: [events[0].id], title: String.localized("recentlyDeletedDeleteConfirmTitle \("一")")))
        let (first, second) = (events[0].id, events[1].id)
        XCTAssertEqual(try remainingObjects(of: first), 1, "只跳確認，還沒刪除")

        try await tapConfirm(viewModel)
        XCTAssertEqual(try remainingObjects(of: first), 0)
        XCTAssertEqual(try remainingObjects(of: second), 1)
        XCTAssertEqual(viewModel.rows.map(\.title), ["二"])
        XCTAssertFalse(viewModel.hasSelection)
    }

    func testPermanentDeleteRemovesTheEventAndEverythingUnderItLeavingOnlyARecord() async throws {
        let event = try makeEvent(title: "花博", bundles: [photoBundle()])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        addLedger(to: event, product: product)
        let other = try makeEvent(title: "別的場次")
        let otherProduct = makeProduct(in: makeCategory(in: other), event: other)
        addLedger(to: other, product: otherProduct)
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        let eventId = event.id, otherId = other.id
        XCTAssertEqual(try remainingObjects(of: eventId), 7, "場次、類別、商品、套餐、交易、作廢、庫存異動")

        let deleted = await eventRepository.permanentlyDeleteEvents([eventId], now: now)

        XCTAssertTrue(deleted)
        XCTAssertEqual(try remainingObjects(of: eventId), 0, "場次與底下所有資料（含交易）都刪掉")
        XCTAssertEqual(try remainingObjects(of: otherId), 6, "別的場次不動")
        XCTAssertEqual(try purgedRecords().map(\.id), [eventId])
        XCTAssertEqual(try purgedRecords().map(\.purgedAt), [now])
        // 在背景刪，畫面用的 context 合併後照常存檔：
        // 合併是排在主執行緒的 context 佇列上，再排一個工作等它先跑完
        await withCheckedContinuation { continuation in context.perform { continuation.resume() } }
        XCTAssertFalse(context.deletedObjects.isEmpty, "合併已發生（刪除的物件留在畫面用的 context）")
        _ = try makeEvent(title: "之後新增")
        XCTAssertNoThrow(try context.save())
        XCTAssertTrue(eventRepository.fetchRecentlyDeletedEvents(now: now).isEmpty)
    }

    func testPermanentDeleteSkipsEventsThatAreNotDeleted() async throws {
        let alive = try makeEvent(title: "沒刪")
        try context.save()

        let deleted = await eventRepository.permanentlyDeleteEvents([alive.id], now: now)
        XCTAssertTrue(deleted)

        XCTAssertEqual(try remainingObjects(of: alive.id), 1)
        XCTAssertTrue(try purgedRecords().isEmpty)
    }

    func testPermanentDeleteClearsThisDevicesRecordsOfTheEvent() async throws {
        let defaults = UserDefaults(suiteName: "RecentlyDeletedTests.localRecords")!
        defaults.removePersistentDomain(forName: "RecentlyDeletedTests.localRecords")
        let event = try makeEvent(title: "花博")
        let kept = try makeEvent(title: "保留")
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        let (eventId, keptId) = (event.id, kept.id)
        for id in [eventId, keptId] {
            PaymentQRCodePreference.setLastUsed(UUID(), eventId: id, defaults: defaults)
            SharedEventRegistry.markShared(id, at: now, defaults: defaults)
            OwnershipLocalState.markLocallyOrdered(id, defaults: defaults)
        }

        let deleted = await eventRepository.permanentlyDeleteEvents([eventId], now: now, defaults: defaults)
        XCTAssertTrue(deleted)

        XCTAssertNil(PaymentQRCodePreference.lastUsedId(eventId: eventId, defaults: defaults))
        XCTAssertNil(SharedEventRegistry.lastSharedAt(eventId, defaults: defaults))
        XCTAssertFalse(OwnershipLocalState.isLocallyOrdered(eventId, defaults: defaults))
        XCTAssertNotNil(PaymentQRCodePreference.lastUsedId(eventId: keptId, defaults: defaults), "別的場次不動")
        XCTAssertNotNil(SharedEventRegistry.lastSharedAt(keptId, defaults: defaults))
        XCTAssertTrue(OwnershipLocalState.isLocallyOrdered(keptId, defaults: defaults))
    }

    func testPermanentlyDeletedEventCannotBeRestored() async throws {
        let event = try makeEvent(title: "花博")
        event.deletedAt = now.addingTimeInterval(-day)
        try context.save()
        let eventId = event.id
        let deleted = await eventRepository.permanentlyDeleteEvents([eventId], now: now)
        XCTAssertTrue(deleted)

        XCTAssertFalse(eventRepository.restoreEvent(eventId))
        XCTAssertFalse(eventRepository.restoreEvents([eventId]))
        XCTAssertEqual(try remainingObjects(of: eventId), 0)
    }

    func testRestoreEventsIsAllOrNothing() throws {
        let events = try makeDeletedEvents(["一"])
        let alive = try makeEvent(title: "沒刪")
        try context.save()

        XCTAssertFalse(eventRepository.restoreEvents([events[0].id, alive.id]))
        XCTAssertNotNil(events[0].deletedAt, "其中一個不能復原 → 全部撤回")
    }

    /// 滿 30 天、還沒到下次啟動永久刪除前：不列出，但資料還在
    func testEventDeletedOver30DaysAgoIsHiddenUntilPurged() throws {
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
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        XCTAssertNil(event.deletedAt)
        XCTAssertNil(category.deletedAt)
        XCTAssertNil(product.deletedAt)
        XCTAssertFalse(category.deletedWithEvent)
        XCTAssertFalse(product.deletedWithEvent)
        XCTAssertEqual(eventRepository.events.map(\.id), [event.id])
    }

    func testRestoreKeepsPreviouslyDeletedProductWithoutTransactions() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let gone = makeProduct(in: category, event: event, name: "先刪")
        let earlier = now.addingTimeInterval(-50 * day)
        gone.deletedAt = earlier
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        XCTAssertEqual(gone.deletedAt, earlier, "先前單獨刪除且沒交易的維持刪除")
        XCTAssertNil(category.deletedAt)
    }

    func testRestoreKeepsPreviouslyDeletedProductAndCategoryEvenWithTransactions() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let sold = makeProduct(in: category, event: event, name: "賣過")
        makeTransaction(in: event, selling: sold, category: category)
        let earlier = now.addingTimeInterval(-50 * day)
        sold.deletedAt = earlier
        category.deletedAt = earlier
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        XCTAssertEqual(sold.deletedAt, earlier, "單獨刪掉的商品就算有交易也維持刪除")
        XCTAssertEqual(category.deletedAt, earlier, "單獨刪掉的類別維持刪除")
        XCTAssertEqual(TransactionRepository(container: container).effectiveSummary(forEventId: event.id).count, 1,
                       "交易照樣算進報表")
    }

    func testRestoreKeepsDisabledState() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let disabled = makeProduct(in: category, event: event, name: "下架", disabled: true)
        let enabled = makeProduct(in: category, event: event, name: "上架", disabled: false)
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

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
        }
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        XCTAssertEqual(product.stock, 7)
    }

    func testRestoreDoesNothingForNonDeletedEvent() throws {
        let event = try makeEvent()
        try context.save()
        XCTAssertFalse(eventRepository.restoreEvent(event.id))
    }

    func testRestoredEventTransactionsCountInReports() throws {
        let event = try makeEvent()
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        makeTransaction(in: event, selling: product, category: category)
        try context.save()
        let repository = TransactionRepository(container: container)
        let before = repository.effectiveSummary(forEventId: event.id)
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-day)))
        XCTAssertTrue(eventRepository.restoreEvent(event.id))

        let after = repository.effectiveSummary(forEventId: event.id)
        XCTAssertEqual(after.count, before.count)
        XCTAssertEqual(after.total, before.total)
        XCTAssertEqual(after.count, 1)
    }

    // MARK: - 滿 30 天永久刪除

    private func makeDeletedEvent(daysAgo: Int) throws -> UUID {
        let event = try makeEvent(bundles: [photoBundle(), photoBundle("第二個套餐")])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        addLedger(to: event, product: product)
        try context.save()
        XCTAssertTrue(eventRepository.deleteEvent(event.id, now: now.addingTimeInterval(-TimeInterval(daysAgo) * day)))
        return event.id
    }

    func testEventsDeletedOver30DaysAgoArePermanentlyDeletedAndRunningAgainChangesNothing() async throws {
        let expired = try makeDeletedEvent(daysAgo: 31)

        let first = await eventRepository.purgeExpiredDeletedEvents(now: now)
        let second = await eventRepository.purgeExpiredDeletedEvents(now: now.addingTimeInterval(day))

        XCTAssertTrue(first)
        XCTAssertTrue(second)

        XCTAssertEqual(try remainingObjects(of: expired), 0)
        XCTAssertEqual(try purgedRecords().map(\.id), [expired], "刪除紀錄只有一筆")
        XCTAssertEqual(try purgedRecords().first?.purgedAt, now, "第二次執行不改刪除時間")
    }

    func testEventsDeletedWithin30DaysAreKept() async throws {
        let expired = try makeDeletedEvent(daysAgo: 31)
        let recent = try makeDeletedEvent(daysAgo: 29)

        let purged = await eventRepository.purgeExpiredDeletedEvents(now: now)

        XCTAssertTrue(purged)
        XCTAssertEqual(try remainingObjects(of: expired), 0)
        XCTAssertEqual(try remainingObjects(of: recent), 8, "未滿 30 天整個保留（含兩個套餐）")
        XCTAssertEqual(eventRepository.fetchRecentlyDeletedEvents(now: now).map(\.id), [recent])
    }

    func testExpiredPurgeClearsThisDevicesRecordsOfTheEvent() async throws {
        let defaults = UserDefaults(suiteName: "RecentlyDeletedTests.expiredLocalRecords")!
        defaults.removePersistentDomain(forName: "RecentlyDeletedTests.expiredLocalRecords")
        let expired = try makeDeletedEvent(daysAgo: 31)
        let recent = try makeDeletedEvent(daysAgo: 29)
        for id in [expired, recent] {
            PaymentQRCodePreference.setLastUsed(UUID(), eventId: id, defaults: defaults)
            SharedEventRegistry.markShared(id, at: now, defaults: defaults)
            OwnershipLocalState.markLocallyOrdered(id, defaults: defaults)
        }

        let purged = await eventRepository.purgeExpiredDeletedEvents(now: now, defaults: defaults)

        XCTAssertTrue(purged)
        XCTAssertNil(PaymentQRCodePreference.lastUsedId(eventId: expired, defaults: defaults))
        XCTAssertNil(SharedEventRegistry.lastSharedAt(expired, defaults: defaults))
        XCTAssertFalse(OwnershipLocalState.isLocallyOrdered(expired, defaults: defaults))
        XCTAssertNotNil(PaymentQRCodePreference.lastUsedId(eventId: recent, defaults: defaults), "未滿 30 天的不動")
        XCTAssertTrue(OwnershipLocalState.isLocallyOrdered(recent, defaults: defaults))
    }

    func testIsRestorableOnlyWithin30Days() {
        XCTAssertTrue(RecentlyDeleted.isRestorable(deletedAt: now.addingTimeInterval(-29 * day), now: now))
        XCTAssertFalse(RecentlyDeleted.isRestorable(deletedAt: now.addingTimeInterval(-30 * day), now: now))
    }

    func testPurgeIgnoresNonDeletedEvents() async throws {
        let event = try makeEvent(bundles: [photoBundle()])
        let category = makeCategory(in: event)
        let product = makeProduct(in: category, event: event)
        try context.save()

        let purged = await eventRepository.purgeExpiredDeletedEvents(now: now.addingTimeInterval(100 * day))
        XCTAssertTrue(purged)

        XCTAssertNotNil(product.imageData)
        XCTAssertEqual(try bundlePhotos(of: event), [Data([1, 2, 3])])
        XCTAssertTrue(try purgedRecords().isEmpty)
    }
}
