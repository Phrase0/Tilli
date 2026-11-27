//
//  HelperRoundTripTests.swift
//  TilliTests
//
//  幫手來回整合測試：兩個 in-memory container 模擬兩台手機，
//  各有自己的裝置 ID（`DeviceIdentity.override`），走使用者真的會走的路——匯出 → BackupCodec 編碼／解碼 → mergeEvent。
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
        let deviceId = UUID()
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
        DeviceIdentity.override = nil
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
        event.ownership = Ownership(deviceId: owner.deviceId, deviceName: owner.name, since: t0)

        let category = CDCategoryEntity(context: ctx)
        category.id = UUID()
        category.name = "甜點"
        category.isDisabled = false
        category.sortOrder = 0
        category.event = event
        category.eventId = event.id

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
        addChange(ctx, product: product, delta: -quantity, reason: .salesOut, transactionId: model.id, at: date)
        return tx
    }

    private func addVoid(_ ctx: NSManagedObjectContext, tx: CDTransactionEntity, product: CDProductEntity,
                         restockQuantity: Int, at date: Date) {
        let void = CDTransactionVoidEntity(context: ctx)
        let model = TransactionVoidModel(id: UUID(), transactionId: tx.id, eventId: tx.eventId, voidedAt: date,
                                         reason: .returned, note: nil, restocked: true, deviceName: "")
        void.update(from: model, context: ctx)
        addChange(ctx, product: product, delta: restockQuantity, reason: .voidRestock,
                  transactionId: tx.id, voidId: model.id, at: date)
    }

    // MARK: - 兩台之間傳檔

    /// 匯出 → 編碼 → 解碼（毫秒取整在這裡發生）
    private func ship(from phone: Phone, scope: BackupScope, now: Date, qrCodeIds: [UUID] = []) throws -> BackupSnapshot {
        DeviceIdentity.override = phone.deviceId
        if phone.context.hasChanges { try phone.context.save() }
        let exported = try BackupExporter.snapshot(scope: scope, qrCodeIds: qrCodeIds, context: phone.context,
                                                   deviceName: phone.name, appVersion: "1.0", now: now)
        return try BackupCodec.decode(BackupCodec.encode(exported))
    }

    /// 使用者點開單一場次檔後按「合併」
    @discardableResult
    private func merge(_ file: BackupSnapshot, into phone: Phone, now: Date) throws -> MergeReport {
        DeviceIdentity.override = phone.deviceId
        guard case .event(let id) = file.manifest.scope else { throw BackupError.eventNotInFile }
        return try BackupImporter.mergeEvent(with: file, eventId: id, incomingQRCodeIds: [],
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
        try merge(file, into: helper, now: now)
    }

    // MARK: - 幫手來回：交易併入、庫存重算、重複合併不重複

    func testHelperImportKeepsIds() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        XCTAssertEqual(try eventCount(on: helper), 1)
        let importedEvent = try XCTUnwrap(try event(s.eventId, on: helper))
        XCTAssertEqual(importedEvent.title, "南港")
        XCTAssertEqual(try XCTUnwrap(try product(s.productId, on: helper)).name, "抹茶大福")
        XCTAssertEqual(helper.repo.effectiveSummary(forEventId: s.eventId).count, 1)
        XCTAssertEqual(try product(s.productId, on: helper)?.stock, 8)
    }

    func testHelperSalesMergeBackWithoutDuplicates() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()
        StockRecalculator.recompute(productIds: [s.productId], in: helper.context)

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        try merge(file, into: owner, now: t(400))

        let summary = owner.repo.effectiveSummary(forEventId: s.eventId)
        XCTAssertEqual(summary.count, 2)
        XCTAssertEqual(summary.total, 210)
        XCTAssertEqual(try product(s.productId, on: owner)?.stock, 7)
        XCTAssertEqual(try eventCount(on: owner), 1)
    }

    func testMergingTwiceIsIdempotent() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()

        let file = try ship(from: helper, scope: .event(s.eventId), now: t(300))
        try merge(file, into: owner, now: t(400))
        let once = (owner.repo.effectiveSummary(forEventId: s.eventId),
                    try product(s.productId, on: owner)?.stock)

        try merge(file, into: owner, now: t(500))
        let twice = (owner.repo.effectiveSummary(forEventId: s.eventId),
                     try product(s.productId, on: owner)?.stock)

        XCTAssertEqual(once.0.count, twice.0.count)
        XCTAssertEqual(once.0.total, twice.0.total)
        XCTAssertEqual(once.1, twice.1)
        XCTAssertEqual(twice.0.count, 2)
    }

    func testHelperImportMarksOwner() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let imported = try XCTUnwrap(try event(s.eventId, on: helper))
        XCTAssertEqual(imported.ownerDeviceId, owner.deviceId)
        XCTAssertEqual(imported.ownerDeviceName, "owner")
        XCTAssertFalse(imported.ownership.isOwned(by: helper.deviceId))
    }

    func testHelperSettingsChangesIgnoredByOwner() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        // 幫手的副本被改（例如舊版 App）：傳回擁有者時設定不採用，交易照樣併入
        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        helperProduct.price = NSDecimalNumber(decimal: 1)
        helperProduct.name = "亂改"
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()

        let report = try merge(try ship(from: helper, scope: .event(s.eventId), now: t(300)), into: owner, now: t(400))

        let ownerProduct = try XCTUnwrap(try product(s.productId, on: owner))
        XCTAssertEqual(ownerProduct.price.decimalValue, 70)
        XCTAssertEqual(ownerProduct.name, "抹茶大福")
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s.eventId).count, 2)
        XCTAssertEqual(report.notices, [])
    }

    func testOwnerDeletedProductCarriedToHelperWithoutQuestion() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let ownerProduct = try XCTUnwrap(try product(s.productId, on: owner))
        SoftDeleteOps.deleteProduct(ownerProduct, now: t(150))
        try owner.context.save()

        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(200)), into: helper, now: t(300))

        XCTAssertNotNil(try product(s.productId, on: helper)?.deletedAt)
    }

    func testHelperDeletedEventRestoredByOwnersFile() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        XCTAssertTrue(SoftDeleteOps.deleteEvent(s.eventId, now: t(150), in: helper.context))
        try helper.context.save()

        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(200)), into: helper, now: t(300))

        XCTAssertNil(try event(s.eventId, on: helper)?.deletedAt)
        XCTAssertNil(try product(s.productId, on: helper)?.deletedAt, "跟著場次被刪的商品一起回來")
        XCTAssertEqual(helper.repo.effectiveSummary(forEventId: s.eventId).count, 1)
    }

    func testOwnerDeletedEventThenHelperReturns() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        addSale(helper.context, product: helperProduct, quantity: 1, at: t(200))
        try helper.context.save()
        XCTAssertTrue(SoftDeleteOps.deleteEvent(s.eventId, now: t(250), in: owner.context))
        try owner.context.save()

        let report = try merge(try ship(from: helper, scope: .event(s.eventId), now: t(300)), into: owner, now: t(400))

        XCTAssertNotNil(try event(s.eventId, on: owner)?.deletedAt, "維持刪除")
        XCTAssertEqual(owner.repo.fetchTransactions(forEventId: s.eventId).count, 2, "交易照樣併入")
        XCTAssertEqual(report.notices, [.mergedIntoDeletedEvent(eventName: "南港")])

        XCTAssertTrue(SoftDeleteOps.restoreEvent(s.eventId, now: t(500), in: owner.context))
        try owner.context.save()
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s.eventId).count, 2)
    }

    func testHelperOrderKeptWhenOwnerSendsNewVersion() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let helperProduct = try XCTUnwrap(try product(s.productId, on: helper))
        helperProduct.sortOrder = 9
        try helper.context.save()
        OwnershipLocalState.markLocallyOrdered(s.eventId, defaults: helper.defaults)
        let ownerProduct = try XCTUnwrap(try product(s.productId, on: owner))
        ownerProduct.price = NSDecimalNumber(decimal: 90)
        try owner.context.save()

        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(200)), into: helper, now: t(300))

        XCTAssertEqual(try product(s.productId, on: helper)?.price.decimalValue, 90)
        XCTAssertEqual(try product(s.productId, on: helper)?.sortOrder, 9)
    }

    func testOwnerOrderUsedWhenHelperNeverReordered() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        try XCTUnwrap(try product(s.productId, on: owner)).sortOrder = 5
        try owner.context.save()

        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(200)), into: helper, now: t(300))

        XCTAssertEqual(try product(s.productId, on: helper)?.sortOrder, 5)
    }

    /// 幫手竄改檔案自稱管理者，傳給另一個幫手與擁有者：設定、收款碼、擁有者都不變（管理權固定）
    func testForgedOwnerChangeAsksOtherHelpers() throws {
        let s = try makeOwnerEvent()
        DeviceIdentity.override = owner.deviceId
        let qr = CDQRCodeEntity(context: owner.context)
        qr.update(from: QRCodeModel(name: "老闆街口", imageData: Data([1]), createdAt: t0), context: owner.context)
        qr.ownership = Ownership(deviceId: owner.deviceId, deviceName: owner.name, since: t0)
        try owner.context.save()
        let third = Phone("third")
        defer { third.tearDown() }
        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(100), qrCodeIds: [qr.id]), into: helper, now: t(100))
        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(100), qrCodeIds: [qr.id]), into: third, now: t(100))

        // helper 竄改：自稱管理者、接手次數 99，改價、把收款碼換成自己的
        var forged = try ship(from: helper, scope: .event(s.eventId), now: t(200), qrCodeIds: [qr.id])
        forged.events[0].owner = Ownership(deviceId: helper.deviceId, deviceName: "helper", since: t(200))
        forged.products[0].price = 1
        forged.qrCodes[0].name = "幫手的碼"
        forged.qrCodes[0].ownership = Ownership(deviceId: helper.deviceId, deviceName: "helper", since: t(200))

        let report = try merge(forged, into: third, now: t(300))
        XCTAssertTrue(report.notices.isEmpty)
        XCTAssertEqual(try product(s.productId, on: third)?.price.decimalValue, 70)
        XCTAssertEqual(try event(s.eventId, on: third)?.ownerDeviceId, owner.deviceId)
        let thirdQR = try XCTUnwrap(try third.context.fetch(CDQRCodeEntity.fetchRequest()).first)
        XCTAssertEqual(thirdQR.name, "老闆街口", "收款碼不會被換掉")
        XCTAssertEqual(thirdQR.ownerDeviceId, owner.deviceId)

        try merge(forged, into: owner, now: t(400))
        XCTAssertEqual(try product(s.productId, on: owner)?.price.decimalValue, 70)
        XCTAssertEqual(try event(s.eventId, on: owner)?.ownerDeviceId, owner.deviceId)
        XCTAssertEqual(try owner.context.fetch(CDQRCodeEntity.fetchRequest()).first?.name, "老闆街口")
    }

    func testHelpersExchangingFilesKeepSettings() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))
        let third = Phone("third")
        defer { third.tearDown() }
        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(100)), into: third, now: t(100))
        // 擁有者改價後只傳給 helper；third 再把舊版傳給 helper → helper 不被舊版蓋掉
        try XCTUnwrap(try product(s.productId, on: owner)).price = NSDecimalNumber(decimal: 85)
        try owner.context.save()
        try merge(try ship(from: owner, scope: .event(s.eventId), now: t(200)), into: helper, now: t(200))
        try merge(try ship(from: third, scope: .event(s.eventId), now: t(300)), into: helper, now: t(300))
        XCTAssertEqual(try product(s.productId, on: helper)?.price.decimalValue, 85)
    }

    func testSecondRoundMergesIntoExistingEvent() throws {
        let s = try makeOwnerEvent()
        try handOverToHelper(s, now: t(100))

        // 擁有者第二輪：改價、再賣一筆，重新匯出
        let ownerProduct = try XCTUnwrap(try product(s.productId, on: owner))
        ownerProduct.price = NSDecimalNumber(decimal: 80)
        addSale(owner.context, product: ownerProduct, quantity: 1, at: t(160))
        try owner.context.save()

        let file = try ship(from: owner, scope: .event(s.eventId), now: t(200))
        try merge(file, into: helper, now: t(300))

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
        try merge(file, into: owner, now: t(400))

        XCTAssertEqual(try product(s.productId, on: owner)?.stock, 10)
        XCTAssertEqual(owner.repo.effectiveSummary(forEventId: s.eventId).count, 0)

        let back = try ship(from: owner, scope: .event(s.eventId), now: t(500))
        try merge(back, into: helper, now: t(600))
        XCTAssertEqual(try product(s.productId, on: helper)?.stock, 10)
    }
}
