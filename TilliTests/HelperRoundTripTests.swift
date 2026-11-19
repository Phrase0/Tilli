//
//  HelperRoundTripTests.swift
//  TilliTests
//
//  幫手來回整合測試（spec §9.4、§12.1 第 84–89 項）：兩個 in-memory container 模擬兩台手機，
//  走使用者真的會走的路——匯出 → BackupCodec 編碼／解碼 → propose → resolve → applyMerge／overwriteEvent。
//  用 repository 的讀取結果斷言（effectiveSummary、庫存），不看快照內部。
//

import XCTest
import CoreData
@testable import Tilli

final class HelperRoundTripTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    /// 一台手機：自己的 container 與 UserDefaults
    private final class Phone {
        let name: String
        let container: NSPersistentContainer
        let defaults: UserDefaults
        private let suite: String
        var context: NSManagedObjectContext { container.viewContext }
        lazy var repo = TransactionRepository(container: container)

        init(_ name: String) {
            self.name = name
            suite = "HelperRoundTripTests.\(name)"
            container = TestStore.makeInMemoryContainer()
            UserDefaults().removePersistentDomain(forName: suite)
            defaults = UserDefaults(suiteName: suite)!
        }

        func tearDown() { UserDefaults().removePersistentDomain(forName: suite) }
    }

    private var owner: Phone!
    private var helper: Phone!

    override func setUp() {
        super.setUp()
        owner = Phone("owner")
        helper = Phone("helper")
    }

    override func tearDown() {
        owner.tearDown()
        helper.tearDown()
        owner = nil
        helper = nil
        super.tearDown()
    }

    // MARK: - 場景

    private struct Scenario {
        let eventId: UUID
        let productId: UUID
        let firstTransactionId: UUID
    }

    /// 擁有者：一個場次、一個商品（進貨 10）、一筆賣 2 個的交易（庫存 8、營收 140）
    private func makeOwnerEvent() throws -> Scenario {
        let ctx = owner.context
        let event = CDEventEntity(context: ctx)
        event.id = UUID()
        event.title = "南港"
        event.startDate = t0
        event.endDate = t(86_400)
        event.dateType = EventDateType.multi.rawValue
        event.createdAt = t0
        event.currency = "TWD"
        event.bundlesData = try JSONEncoder().encode([BundleModel]())
        event.discountsData = try JSONEncoder().encode([DiscountModel]())
        event.updatedAt = t0

        let category = CDCategoryEntity(context: ctx)
        category.id = UUID()
        category.name = "甜點"
        category.createdAt = t0
        category.isDisabled = false
        category.sortOrder = 0
        category.event = event
        category.eventId = event.id
        category.updatedAt = t0

        let product = CDProductEntity(context: ctx)
        product.id = UUID()
        product.eventId = event.id
        product.name = "抹茶大福"
        product.price = NSDecimalNumber(decimal: 70)
        product.stock = 0
        product.categoryId = category.id
        product.category = category
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = t0
        product.updatedAt = t0

        addChange(ctx, product: product, delta: 10, reason: .purchase, at: t(1))
        let tx = addSale(ctx, product: product, quantity: 2, at: t(5))
        try ctx.save()
        StockRecalculator.recompute(productIds: [product.id], in: ctx)
        try ctx.save()
        return Scenario(eventId: event.id, productId: product.id, firstTransactionId: tx.id)
    }

    @discardableResult
    private func addChange(_ ctx: NSManagedObjectContext, product: CDProductEntity, delta: Int,
                           reason: InventoryChangeReason, transactionId: UUID? = nil, voidId: UUID? = nil,
                           at date: Date) -> CDInventoryChangeEntity {
        let c = CDInventoryChangeEntity(context: ctx)
        c.update(from: InventoryChangeModel(productId: product.id, change: delta, reason: reason,
                                            transactionId: transactionId, timestamp: date,
                                            eventId: product.eventId), context: ctx)
        c.voidId = voidId
        c.event = product.category.event
        c.product = product
        c.updatedAt = date
        return c
    }

    /// 賣出：一筆交易加一筆銷售出庫異動
    @discardableResult
    private func addSale(_ ctx: NSManagedObjectContext, product: CDProductEntity, quantity: Int,
                         at date: Date) -> CDTransactionEntity {
        let price = product.price.decimalValue
        let item = SummaryItemModel.mock(productId: product.id, name: product.name, price: price,
                                         categoryId: product.categoryId, quantity: quantity, timestamp: date)
        let model = TransactionModel.mock(eventId: product.eventId, eventTitle: "南港", items: [item],
                                          totalAmount: MoneyHelper.multiply(price, Decimal(quantity)),
                                          timestamp: date)
        let tx = CDTransactionEntity(context: ctx)
        tx.update(from: model, context: ctx)
        tx.event = product.category.event
        tx.updatedAt = date
        addChange(ctx, product: product, delta: -quantity, reason: .salesOut, transactionId: model.id, at: date)
        return tx
    }

    private func addVoid(_ ctx: NSManagedObjectContext, tx: CDTransactionEntity, product: CDProductEntity,
                         restockQuantity: Int, at date: Date) {
        let void = CDTransactionVoidEntity(context: ctx)
        let model = TransactionVoidModel(id: UUID(), transactionId: tx.id, eventId: tx.eventId, voidedAt: date,
                                         reason: .returned, note: nil, restocked: true, deviceName: "")
        void.update(from: model, context: ctx)
        void.updatedAt = date
        addChange(ctx, product: product, delta: restockQuantity, reason: .voidRestock,
                  transactionId: tx.id, voidId: model.id, at: date)
    }

    // MARK: - 兩台之間傳檔

    /// 匯出 → 編碼 → 解碼（毫秒取整在這裡發生）
    private func ship(from phone: Phone, scope: BackupScope, now: Date) throws -> BackupSnapshot {
        if phone.context.hasChanges { try phone.context.save() }
        let exported = try BackupExporter.snapshot(scope: scope, context: phone.context, deviceName: phone.name,
                                                   appVersion: "1.0", now: now)
        return try BackupCodec.decode(BackupCodec.encode(exported))
    }

    private func local(_ phone: Phone, now: Date) throws -> BackupSnapshot {
        try BackupExporter.snapshot(scope: .full, context: phone.context, deviceName: phone.name,
                                    appVersion: "1.0", now: now)
    }

    /// 使用者點開檔案後按預設選擇合併
    @discardableResult
    private func mergeWithDefaults(_ file: BackupSnapshot, into phone: Phone, now: Date) throws -> MergeReport {
        let proposal = BackupMerger.propose(local: try local(phone, now: now), incoming: file)
        return try mergeWith(proposal, decision: BackupMerger.defaultDecision(for: proposal), file: file,
                             into: phone, now: now)
    }

    private func mergeWith(_ proposal: MergeProposal, decision: MergeDecision, file: BackupSnapshot,
                           into phone: Phone, now: Date) throws -> MergeReport {
        let result = BackupMerger.resolve(proposal, local: try local(phone, now: now), decision: decision, now: now)
        return try BackupImporter.applyMerge(result, incomingScope: file.manifest.scope, incomingQRCodeIds: [],
                                             context: phone.context, now: now, defaults: phone.defaults)
    }

    // MARK: - 讀取

    private func product(_ id: UUID, on phone: Phone) throws -> CDProductEntity? {
        let request: NSFetchRequest<CDProductEntity> = CDProductEntity.fetchRequest()
        return try phone.context.fetch(request).first { $0.id == id }
    }

    private func event(_ id: UUID, on phone: Phone) throws -> CDEventEntity? {
        let request: NSFetchRequest<CDEventEntity> = CDEventEntity.fetchRequest()
        return try phone.context.fetch(request).first { $0.id == id }
    }

    private func eventCount(on phone: Phone) throws -> Int {
        try phone.context.count(for: CDEventEntity.fetchRequest())
    }

    /// 擁有者把場次傳給幫手（幫手原本是空的）
    private func handOverToHelper(_ s: Scenario, now: Date) throws {
        let file = try ship(from: owner, scope: .event(s.eventId), now: now)
        try mergeWithDefaults(file, into: helper, now: now)
    }

    // MARK: - 84–89

    func testHelperImportKeepsIds_84() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        XCTAssertEqual(try eventCount(on: helper), 1)
        let importedEvent = try XCTUnwrap(try event(s.eventId, on: helper))
        XCTAssertEqual(importedEvent.title, "南港")
        XCTAssertEqual(try XCTUnwrap(try product(s.productId, on: helper)).name, "抹茶大福")
        XCTAssertEqual(helper.repo.effectiveSummary(forEventId: s.eventId).count, 1)
        XCTAssertEqual(try product(s.productId, on: helper)?.stock, 8)
    }

    func testHelperSalesMergeBackWithoutDuplicates_85() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()
        StockRecalculator.recompute(productIds: [s.productId], in: helper.context)

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        try mergeWithDefaults(file, into: owner, now: t(400))

        let summary = owner.repo.effectiveSummary(forEventId: s.eventId)
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.total, 210)
        XCTAssertEqual(try product(s.productId, on: owner)?.stock, 7)
        XCTAssertEqual(try eventCount(on: owner), 1)
    }

    func testMergingTwiceIsIdempotent_86() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        try mergeWithDefaults(file, into: owner, now: t(400))
        let once = (owner.repo.effectiveSummary(forEventId: s.eventId),
                    try product(s.productId, on: owner)?.stock)

        try mergeWithDefaults(file, into: owner, now: t(500))
        let twice = (owner.repo.effectiveSummary(forEventId: s.eventId),
                     try product(s.productId, on: owner)?.stock)

        XCTAssertEqual(once.0.count, twice.0.count)
        XCTAssertEqual(once.0.total, twice.0.total)
        XCTAssertEqual(once.1, twice.1)
        XCTAssertEqual(twice.0.count, 2)
    }

    func testHelperDeletedProductAskedOnceThenKept_87() throws {
        let s = try makeOwnerEvent()
        // 另一個沒有交易的商品，幫手把它刪掉
        let base = try XCTUnwrap(try product(s.productId, on: owner))
        let spare = CDProductEntity(context: owner.context)
        spare.id = UUID()
        spare.eventId = s.eventId
        spare.name = "備用商品"
        spare.price = NSDecimalNumber(decimal: 30)
        spare.stock = 0
        spare.categoryId = base.categoryId
        spare.category = base.category
        spare.isDisabled = false
        spare.sortOrder = 1
        spare.createdAt = t0
        spare.updatedAt = t0
        try owner.context.save()
        let spareId = spare.id

        try handOverToHelper(s, now: t(100))
        let helperSpare = try XCTUnwrap(try product(spareId, on: helper))
        SoftDeleteOps.deleteProduct(helperSpare, now: t(150))
        try helper.context.save()

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        let proposal = BackupMerger.propose(local: try local(owner, now: t(400)), incoming: file)
        XCTAssertEqual(proposal.deletions.map(\.ref), [.product(spareId)])

        // 擁有者選保留
        try mergeWith(proposal, decision: MergeDecision(delete: [], restoreEventIds: []), file: file,
                      into: owner, now: t(400))
        XCTAssertNil(try product(spareId, on: owner)?.deletedAt)

        // 同一份檔案再合併：不再問
        let again = BackupMerger.propose(local: try local(owner, now: t(500)), incoming: file)
        XCTAssertTrue(again.deletions.isEmpty)
        try mergeWithDefaults(file, into: owner, now: t(500))
        XCTAssertNil(try product(spareId, on: owner)?.deletedAt)
    }

    func testOwnerDeletedEventThenHelperReturns_88() throws {
        // 勾選復原 → 場次回來、交易出現在報表
        let s1 = try makeOwnerEvent()
        try handOverToHelper(s1, now: t(100))
        let helperProduct = try XCTUnwrap(try product(s1.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()
        XCTAssertTrue(SoftDeleteOps.deleteEvent(s1.eventId, now: t(250), in: owner.context))
        try owner.context.save()

        let file = try ship(from: helper, scope: .event(s1.eventId), now: t(300))
        let proposal = BackupMerger.propose(local: try local(owner, now: t(400)), incoming: file)
        XCTAssertEqual(proposal.restores.map(\.eventId), [s1.eventId])
        XCTAssertEqual(proposal.restores.first?.newTransactionCount, 1)

        try mergeWith(proposal, decision: BackupMerger.defaultDecision(for: proposal), file: file,
                      into: owner, now: t(400))
        XCTAssertNil(try event(s1.eventId, on: owner)?.deletedAt)
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s1.eventId).count, 2)

        // 不勾 → 場次維持刪除，交易仍在；之後在最近刪除復原也看得到
        tearDown()
        setUp()
        let s2 = try makeOwnerEvent()
        try handOverToHelper(s2, now: t(100))
        let helperProduct2 = try XCTUnwrap(try product(s2.productId, on: helper))
        addSale(helper.context, product: helperProduct2, quantity: 1, at: t(200))
        try helper.context.save()
        XCTAssertTrue(SoftDeleteOps.deleteEvent(s2.eventId, now: t(250), in: owner.context))
        try owner.context.save()

        let file2 = try ship(from: helper, scope: .event(s2.eventId), now: t(300))
        let proposal2 = BackupMerger.propose(local: try local(owner, now: t(400)), incoming: file2)
        try mergeWith(proposal2, decision: MergeDecision(delete: [], restoreEventIds: []), file: file2,
                      into: owner, now: t(400))
        XCTAssertNotNil(try event(s2.eventId, on: owner)?.deletedAt)
        XCTAssertEqual(owner.repo.fetchTransactions(forEventId: s2.eventId).count, 2)

        XCTAssertTrue(SoftDeleteOps.restoreEvent(s2.eventId, now: t(500), in: owner.context))
        try owner.context.save()
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s2.eventId).count, 2)
    }

    func testSecondRoundMergesIntoExistingEvent_89() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        // 擁有者第二輪：改價、再賣一筆，重新匯出
        let ownerProduct = try XCTUnwrap(try product(s.productId, on: owner))
        ownerProduct.price = NSDecimalNumber(decimal: 80)
        ownerProduct.updatedAt = t(150)
        addSale(owner.context, product: ownerProduct, quantity: 1, at: t(160))
        try owner.context.save()

        let file = try ship(from: owner, scope: .event(s.eventId), now: t(200))
        try mergeWithDefaults(file, into: helper, now: t(300))

        XCTAssertEqual(try eventCount(on: helper), 1)
        XCTAssertEqual(try product(s.productId, on: helper)?.price.decimalValue, 80)
        XCTAssertEqual(helper.repo.effectiveSummary(forEventId: s.eventId).count, 2)
        XCTAssertEqual(try product(s.productId, on: helper)?.stock, 7)
    }

    func testDoubleVoidRestocksOnce() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        // 兩台各自作廢同一筆交易（賣 2 個），各自回補 2
        for (phone, at) in [(owner!, t(200)), (helper!, t(210))] {
            let tx = try XCTUnwrap(try phone.context.fetch(CDTransactionEntity.fetchRequest())
                .first { $0.id == s.firstTransactionId })
            let p = try XCTUnwrap(try product(s.productId, on: phone))
            addVoid(phone.context, tx: tx, product: p, restockQuantity: 2, at: at)
            try phone.context.save()
            StockRecalculator.recompute(productIds: [s.productId], in: phone.context)
            try phone.context.save()
            XCTAssertEqual(try product(s.productId, on: phone)?.stock, 10)
        }

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        try mergeWithDefaults(file, into: owner, now: t(400))

        XCTAssertEqual(try product(s.productId, on: owner)?.stock, 10)
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s.eventId).count, 0)

        let back = try ship(from: owner, scope: .event(s.eventId), now: t(500))
        try mergeWithDefaults(back, into: helper, now: t(600))
        XCTAssertEqual(try product(s.productId, on: helper)?.stock, 10)
    }
}
