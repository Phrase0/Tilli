//
//  BackupImporterTests.swift
//  TilliTests
//
//  匯入寫入：覆蓋（整個 App／單一場次）與合併，一次存檔、失敗全部撤回。
//  測試名稱的編號對應 spec §12.1。
//

import XCTest
import CoreData
@testable import Tilli

final class BackupImporterTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private var now: Date { t0.addingTimeInterval(1_000) }
    private let suiteName = "BackupImporterTests"
    private var defaults: UserDefaults!
    private var bundleImageIds: [UUID] = []

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        for id in bundleImageIds { BundleImageStore.restore(nil, for: id) }
        bundleImageIds = []
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - Fixtures（直接建 CDxxxEntity）

    @discardableResult
    private func makeEvent(_ ctx: NSManagedObjectContext, id: UUID = UUID(), title: String,
                           updatedAt: Date? = nil, deletedAt: Date? = nil, purgedAt: Date? = nil,
                           bundles: [BundleModel] = [], discounts: [DiscountModel] = []) -> CDEventEntity {
        let e = CDEventEntity(context: ctx)
        e.id = id
        e.title = title
        e.startDate = t0
        e.endDate = t(86_400)
        e.dateType = EventDateType.multi.rawValue
        e.createdAt = t0
        e.currency = "TWD"
        e.bundlesData = try? JSONEncoder().encode(bundles)
        e.discountsData = try? JSONEncoder().encode(discounts)
        e.updatedAt = updatedAt ?? t0
        e.deletedAt = deletedAt
        e.purgedAt = purgedAt
        return e
    }

    @discardableResult
    private func makeCategory(_ ctx: NSManagedObjectContext, event: CDEventEntity, name: String = "甜點",
                              sortOrder: Int16 = 0, deletedAt: Date? = nil,
                              deletedWithEvent: Bool = false) -> CDCategoryEntity {
        let c = CDCategoryEntity(context: ctx)
        c.id = UUID()
        c.name = name
        c.createdAt = t0
        c.isDisabled = false
        c.sortOrder = sortOrder
        c.event = event
        c.eventId = event.id
        c.updatedAt = t0
        c.deletedAt = deletedAt
        c.deletedWithEvent = deletedWithEvent
        return c
    }

    @discardableResult
    private func makeProduct(_ ctx: NSManagedObjectContext, category: CDCategoryEntity, name: String = "抹茶大福",
                             price: Decimal = 70, stock: Int32 = 0, updatedAt: Date? = nil,
                             deletedAt: Date? = nil, deletedWithEvent: Bool = false) -> CDProductEntity {
        let p = CDProductEntity(context: ctx)
        p.id = UUID()
        p.eventId = category.event.id
        p.name = name
        p.price = NSDecimalNumber(decimal: price)
        p.stock = stock
        p.categoryId = category.id
        p.category = category
        p.isDisabled = false
        p.sortOrder = 0
        p.createdAt = t0
        p.updatedAt = updatedAt ?? t0
        p.deletedAt = deletedAt
        p.deletedWithEvent = deletedWithEvent
        return p
    }

    @discardableResult
    private func makeTransaction(_ ctx: NSManagedObjectContext, event: CDEventEntity, product: CDProductEntity,
                                 quantity: Int = 1, price: Decimal = 70) -> CDTransactionEntity {
        let tx = CDTransactionEntity(context: ctx)
        tx.update(from: transactionModel(eventId: event.id, productId: product.id, categoryId: product.categoryId,
                                         quantity: quantity, price: price), context: ctx)
        tx.event = event
        tx.updatedAt = t(5)
        return tx
    }

    @discardableResult
    private func makeChange(_ ctx: NSManagedObjectContext, product: CDProductEntity, delta: Int,
                            reason: InventoryChangeReason, transactionId: UUID? = nil) -> CDInventoryChangeEntity {
        let c = CDInventoryChangeEntity(context: ctx)
        c.update(from: InventoryChangeModel(productId: product.id, change: delta, reason: reason,
                                            transactionId: transactionId, timestamp: t(5),
                                            eventId: product.eventId), context: ctx)
        c.event = product.category.event
        c.product = product
        c.updatedAt = t(5)
        return c
    }

    @discardableResult
    private func makeQRCode(_ ctx: NSManagedObjectContext, name: String, sortOrder: Int16 = 0,
                            deleted: Bool = false) -> CDQRCodeEntity {
        let qr = CDQRCodeEntity(context: ctx)
        qr.update(from: QRCodeModel(name: name, imageData: deleted ? nil : Data([7]), sortOrder: Int(sortOrder),
                                    createdAt: t0, updatedAt: t0, deletedAt: deleted ? t0 : nil), context: ctx)
        qr.updatedAt = t0
        return qr
    }

    private func makeProfile(_ ctx: NSManagedObjectContext, name: String) {
        let p = CDUserProfileEntity(context: ctx)
        p.update(from: UserProfileModel(id: UUID(), name: name, imageData: Data([5]), createdAt: t0, updatedAt: t0))
    }

    private func transactionModel(id: UUID = UUID(), eventId: UUID, productId: UUID, categoryId: UUID = UUID(),
                                  quantity: Int = 1, price: Decimal = 70) -> TransactionModel {
        let item = SummaryItemModel.mock(productId: productId, name: "抹茶大福", price: price, categoryId: categoryId,
                                         quantity: quantity, timestamp: t(5))
        return TransactionModel.mock(id: id, eventId: eventId, eventTitle: "南港", items: [item],
                                     totalAmount: MoneyHelper.multiply(price, Decimal(quantity)), timestamp: t(5))
    }

    private func saveImage(_ bytes: [UInt8], for bundleId: UUID) {
        BundleImageStore.restore(Data(bytes), for: bundleId)
        bundleImageIds.append(bundleId)
    }

    private func export(_ ctx: NSManagedObjectContext, _ scope: BackupScope = .full,
                        qr: [UUID] = []) throws -> BackupSnapshot {
        if ctx.hasChanges { try ctx.save() }
        return try BackupExporter.snapshot(scope: scope, qrCodeIds: qr, context: ctx, deviceName: "我的 iPhone",
                                           appVersion: "1.0", now: now)
    }

    private func fetch<T: NSManagedObject>(_ type: T.Type, _ ctx: NSManagedObjectContext? = nil) throws -> [T] {
        try (ctx ?? context).fetch(NSFetchRequest<T>(entityName: String(describing: type)))
    }

    private func product(_ id: UUID) throws -> CDProductEntity? {
        try fetch(CDProductEntity.self).first { $0.id == id }
    }

    private func event(_ id: UUID) throws -> CDEventEntity? {
        try fetch(CDEventEntity.self).first { $0.id == id }
    }

    /// 以預設選擇（刪除清單依 defaultSelected、復原清單全勾）合併進 `context`
    private func merge(_ incoming: BackupSnapshot, scope: BackupScope = .full,
                       qrIds: [UUID] = []) throws -> MergeReport {
        let local = try export(context)
        let p = BackupMerger.propose(local: local, incoming: incoming)
        let r = BackupMerger.resolve(p, local: local, decision: BackupMerger.defaultDecision(for: p), now: now)
        return try BackupImporter.applyMerge(r, incomingScope: scope, incomingQRCodeIds: qrIds, context: context,
                                             now: now, defaults: defaults)
    }

    /// 每種 entity、每個欄位（含 tombstone、套餐照片）都有值的完整資料
    private func populateEverything(_ ctx: NSManagedObjectContext) {
        var deletedBundle = BundleModel.fixedMock(name: "已刪套餐", price: 50)
        deletedBundle.deletedAt = t0
        var deletedDiscount = DiscountModel.amount(5)
        deletedDiscount.deletedAt = t0
        let bundle = BundleModel.fixedMock(name: "套餐", price: 100)

        let alive = makeEvent(ctx, title: "南港", bundles: [bundle, deletedBundle],
                              discounts: [.percentage(10), deletedDiscount])
        let category = makeCategory(ctx, event: alive)
        let p = makeProduct(ctx, category: category, stock: 7)
        p.imageData = Data([1, 2])
        makeProduct(ctx, category: category, name: "已刪", deletedAt: t0)
        makeCategory(ctx, event: alive, name: "已刪類別", sortOrder: 1, deletedAt: t0)
        let tx = makeTransaction(ctx, event: alive, product: p)
        tx.paymentQRCodeId = UUID()
        tx.paymentQRCodeName = "碼"
        tx.occurredAt = t(3)
        let void = CDTransactionVoidEntity(context: ctx)
        void.update(from: TransactionVoidModel(id: UUID(), transactionId: tx.id, eventId: alive.id, voidedAt: t(6),
                                               reason: .returned, note: "備註", restocked: true,
                                               deviceName: "iPhone A"), context: ctx)
        void.updatedAt = t(6)
        let change = makeChange(ctx, product: p, delta: 1, reason: .voidRestock, transactionId: tx.id)
        change.voidId = void.id
        change.bundleId = bundle.id
        change.bundleName = "套餐"
        change.customReason = "自訂"

        let purged = makeEvent(ctx, title: "已永久刪除", deletedAt: t0, purgedAt: t(1))
        purged.createdAt = t(1)
        let purgedCategory = makeCategory(ctx, event: purged, sortOrder: 2, deletedAt: t0, deletedWithEvent: true)
        makeProduct(ctx, category: purgedCategory, deletedAt: t0, deletedWithEvent: true)

        makeQRCode(ctx, name: "活", sortOrder: 0)
        makeQRCode(ctx, name: "刪", sortOrder: 1, deleted: true)
        makeProfile(ctx, name: "我")
        saveImage([1, 2, 3], for: bundle.id)
        saveImage([4], for: deletedBundle.id)
    }

    // MARK: - 覆蓋（整個 App）

    func testOverwriteRoundTripIsIdentical_45_75() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        populateEverything(source)
        let file = try BackupCodec.encode(export(source))
        let incoming = try BackupCodec.decode(file)

        try BackupImporter.overwrite(with: incoming, context: context, now: now, defaults: defaults)

        var again = try export(context)
        again.manifest = incoming.manifest
        XCTAssertEqual(again, incoming)
        XCTAssertFalse(context.hasChanges)
    }

    func testOverwriteLeavesNothingFromBefore_76() throws {
        let oldBundle = BundleModel.fixedMock(name: "舊套餐")
        let old = makeEvent(context, title: "舊場次", bundles: [oldBundle])
        let oldCategory = makeCategory(context, event: old, name: "舊刪除", deletedAt: t0)
        makeProduct(context, category: oldCategory, deletedAt: t0)
        makeEvent(context, title: "舊 tombstone", deletedAt: t0)
        makeQRCode(context, name: "舊碼")
        makeProfile(context, name: "舊的我")
        saveImage([9], for: oldBundle.id)
        try context.save()

        let source = TestStore.makeInMemoryContainer().viewContext
        let newEvent = makeEvent(source, title: "新場次")
        makeCategory(source, event: newEvent, name: "新類別")
        let incoming = try export(source)

        try BackupImporter.overwrite(with: incoming, context: context, now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.title), ["新場次"])
        XCTAssertEqual(try fetch(CDCategoryEntity.self).map(\.name), ["新類別"])
        XCTAssertTrue(try fetch(CDProductEntity.self).isEmpty)
        XCTAssertTrue(try fetch(CDQRCodeEntity.self).isEmpty)
        XCTAssertTrue(try fetch(CDUserProfileEntity.self).isEmpty, "備份沒有個人資料 → 這台也沒有")
        XCTAssertNil(BundleImageStore.data(for: oldBundle.id), "舊的套餐照片檔已刪除")
    }

    func testOverwriteAllowedWhenDeviceHasData_77c() throws {
        populateEverything(context)
        try context.save()
        let source = TestStore.makeInMemoryContainer().viewContext
        makeEvent(source, title: "備份裡的場次")
        makeQRCode(source, name: "備份碼")
        makeProfile(source, name: "備份的我")
        let incoming = try export(source)

        XCTAssertNoThrow(try BackupImporter.overwrite(with: incoming, context: context, now: now, defaults: defaults))

        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.title), ["備份裡的場次"])
        XCTAssertEqual(try fetch(CDQRCodeEntity.self).map(\.name), ["備份碼"])
        XCTAssertEqual(try fetch(CDUserProfileEntity.self).map(\.name), ["備份的我"])
        XCTAssertTrue(try fetch(CDTransactionEntity.self).isEmpty)
    }

    // MARK: - 合併

    func testMergeAppliesDeletionsAndRestores_70() throws {
        let e1 = makeEvent(context, title: "E1")
        let c1 = makeCategory(context, event: e1)
        let p1 = makeProduct(context, category: c1)
        let e2 = makeEvent(context, title: "E2", deletedAt: t0)
        let c2 = makeCategory(context, event: e2, deletedAt: t0, deletedWithEvent: true)
        let p2 = makeProduct(context, category: c2, deletedAt: t0, deletedWithEvent: true)
        var incoming = try export(context)

        // A：永久刪除了 E1；在 B 刪除之後改過 E2（改名）
        let i1 = incoming.events.firstIndex { $0.id == e1.id }!
        incoming.events[i1].deletedAt = t(10)
        incoming.events[i1].purgedAt = t(11)
        incoming.events[i1].updatedAt = t(11)
        let i2 = incoming.events.firstIndex { $0.id == e2.id }!
        incoming.events[i2].deletedAt = nil
        incoming.events[i2].title = "E2 改"
        incoming.events[i2].updatedAt = t(20)

        _ = try merge(incoming)

        XCTAssertEqual(try event(e1.id)?.deletedAt, now)
        XCTAssertEqual(try event(e1.id)?.purgedAt, t(11), "R10：A 已永久刪除 → 也帶上 purgedAt")
        XCTAssertEqual(try product(p1.id)?.deletedAt, now)
        XCTAssertNil(try event(e2.id)?.deletedAt)
        XCTAssertEqual(try event(e2.id)?.title, "E2 改", "R11：復原採用 A 較新的欄位")
        XCTAssertNil(try product(p2.id)?.deletedAt, "跟場次一起刪的商品一起復原")
        XCTAssertFalse(context.hasChanges)
    }

    func testMergeRecomputesStockAndReportsOversold() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, name: "抹茶大福", stock: 4)
        makeChange(context, product: p, delta: 10, reason: .purchase)
        let localSale = makeTransaction(context, event: e, product: p, quantity: 6)
        makeChange(context, product: p, delta: -6, reason: .salesOut, transactionId: localSale.id)
        var incoming = try export(context)

        let otherSale = transactionModel(eventId: e.id, productId: p.id, categoryId: c.id, quantity: 6)
        incoming.transactions.append(otherSale)
        incoming.inventoryChanges.append(InventoryChangeModel(productId: p.id, change: -6, reason: .salesOut,
                                                              transactionId: otherSale.id, timestamp: t(7),
                                                              eventId: e.id))

        let report = try merge(incoming)

        XCTAssertEqual(try product(p.id)?.stock, -2)
        XCTAssertEqual(report.oversold, [OversoldItem(eventName: "南港", productName: "抹茶大福", count: 2)])
    }

    func testMergeReportsPriceMismatchesAfterMerge() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, name: "抹茶大福", price: 70, updatedAt: t(50))
        makeTransaction(context, event: e, product: p, quantity: 4, price: 60) // B 原本就有的不比
        var incoming = try export(context)

        let i = incoming.products.firstIndex { $0.id == p.id }!
        incoming.products[i].price = 60
        incoming.products[i].updatedAt = t(1) // 比 B 舊：合併後價格維持 70
        let sold = transactionModel(eventId: e.id, productId: p.id, categoryId: c.id, quantity: 1, price: 60)
        let voided = transactionModel(eventId: e.id, productId: p.id, categoryId: c.id, quantity: 2, price: 60)
        incoming.transactions += [sold, voided]
        incoming.voids.append(TransactionVoidModel(id: UUID(), transactionId: voided.id, eventId: e.id,
                                                   voidedAt: t(8), reason: .other, note: nil, restocked: false))

        let report = try merge(incoming)

        XCTAssertEqual(report.priceMismatches, [PriceMismatch(eventName: "南港", productName: "抹茶大福",
                                                              soldPrice: 60, currentPrice: 70, quantity: 1,
                                                              difference: 10, currency: .twd)])
    }

    func testEventImportSetsLastUsedQRCode_79() throws {
        let e = makeEvent(context, title: "南港")
        var incoming = try export(context, .event(e.id))
        let first = QRCodeModel(name: "老闆的碼", sortOrder: 0, createdAt: t0, updatedAt: t0)
        let second = QRCodeModel(name: "另一個碼", sortOrder: 1, createdAt: t0, updatedAt: t0)
        incoming.qrCodes = [first, second]

        _ = try merge(incoming, scope: .event(e.id), qrIds: [first.id, second.id])

        XCTAssertEqual(PaymentQRCodePreference.lastUsedId(eventId: e.id, defaults: defaults), first.id)
        XCTAssertEqual(Set(try fetch(CDQRCodeEntity.self).map(\.id)), [first.id, second.id])
    }

    func testEventImportMarksEventShared_93() throws {
        let e = makeEvent(context, title: "南港", updatedAt: t(2))
        let incoming = try export(context, .event(e.id))

        _ = try merge(incoming, scope: .event(e.id))

        XCTAssertEqual(SharedEventRegistry.lastSharedAt(e.id, defaults: defaults), now)
        XCTAssertEqual(try event(e.id)?.updatedAt, t(2), "共用紀錄不寫進場次")

        let other = makeEvent(context, title: "內湖")
        try context.save()
        _ = try merge(try export(context), scope: .full)
        XCTAssertNil(SharedEventRegistry.lastSharedAt(other.id, defaults: defaults), "整個 App 的檔不標記")
    }

    func testImportPostsLocalDataDidChange() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let full = try export(source)
        let single = try export(source, .event(e.id))

        let overwrite = expectation(forNotification: .localDataDidChange, object: nil)
        overwrite.assertForOverFulfill = false
        try BackupImporter.overwrite(with: full, context: context, now: now, defaults: defaults)
        wait(for: [overwrite], timeout: 1)

        let eventOverwrite = expectation(forNotification: .localDataDidChange, object: nil)
        eventOverwrite.assertForOverFulfill = false
        try BackupImporter.overwriteEvent(with: single, eventId: e.id, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)
        wait(for: [eventOverwrite], timeout: 1)

        let merged = expectation(forNotification: .localDataDidChange, object: nil)
        merged.assertForOverFulfill = false
        _ = try merge(single, scope: .event(e.id))
        wait(for: [merged], timeout: 1)
    }

    /// 匯入進來的資料帶著舊的 updatedAt（流水帳用原本的時間），自動備份看不出有變更：
    /// 每種匯入成功都要記下「這台資料變更」的時間（I2）
    func testEveryImportRecordsLocalDataChangeForAutoBackup() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let full = try export(source)
        let single = try export(source, .event(e.id))
        let key = AutoBackupScheduler.lastLocalDataChangeKey

        try BackupImporter.overwrite(with: full, context: context, now: now, defaults: defaults)
        XCTAssertEqual(AutoBackupScheduler.lastLocalDataChangeAt(defaults: defaults), now, "overwrite")

        defaults.removeObject(forKey: key)
        try BackupImporter.overwriteEvent(with: single, eventId: e.id, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)
        XCTAssertEqual(AutoBackupScheduler.lastLocalDataChangeAt(defaults: defaults), now, "overwriteEvent")

        defaults.removeObject(forKey: key)
        _ = try merge(single, scope: .event(e.id))
        XCTAssertEqual(AutoBackupScheduler.lastLocalDataChangeAt(defaults: defaults), now, "applyMerge")
    }

    // MARK: - 覆蓋（單一場次）

    func testEventOverwriteReplacesOnlyThatEvent_77() throws {
        let oldBundle = BundleModel.fixedMock(name: "舊套餐")
        let nangang = makeEvent(context, title: "南港", bundles: [oldBundle])
        let oldCategory = makeCategory(context, event: nangang)
        let oldProduct = makeProduct(context, category: oldCategory)
        let oldSale = makeTransaction(context, event: nangang, product: oldProduct)
        makeChange(context, product: oldProduct, delta: -1, reason: .salesOut, transactionId: oldSale.id)
        saveImage([1], for: oldBundle.id)

        let neihu = makeEvent(context, title: "內湖", updatedAt: t(3))
        let neihuCategory = makeCategory(context, event: neihu)
        let neihuProduct = makeProduct(context, category: neihuCategory, name: "內湖商品", stock: 3)
        let localQR = makeQRCode(context, name: "我的碼")
        makeProfile(context, name: "我")
        try context.save()
        // 覆蓋後舊的 entity 已從 store 移除，先記下 id
        let nangangId = nangang.id, oldProductId = oldProduct.id

        let newBundle = BundleModel.fixedMock(name: "新套餐")
        let categoryId = UUID(), productId = UUID()
        let sale = transactionModel(eventId: nangangId, productId: productId, categoryId: categoryId, quantity: 2)
        let helperQR = QRCodeModel(name: "幫手碼", sortOrder: 0, createdAt: t0, updatedAt: t0)
        let incoming = BackupSnapshot(
            manifest: BackupManifest(scope: .event(nangangId)),
            events: [EventRecord(id: nangangId, updatedAt: t(9), title: "南港改", currency: "TWD",
                                 dateType: "single", startDate: t0, createdAt: t0, bundles: [newBundle])],
            categories: [CategoryRecord(id: categoryId, updatedAt: t0, name: "飲料", eventId: nangangId,
                                        createdAt: t0)],
            products: [ProductRecord(id: productId, updatedAt: t0, name: "茶", categoryId: categoryId,
                                     eventId: nangangId, price: 50, stock: 99, createdAt: t0)],
            transactions: [sale],
            inventoryChanges: [
                InventoryChangeModel(productId: productId, change: 5, reason: .purchase, timestamp: t0,
                                     eventId: nangangId),
                InventoryChangeModel(productId: productId, change: -2, reason: .salesOut, transactionId: sale.id,
                                     timestamp: t(5), eventId: nangangId),
            ],
            qrCodes: [helperQR],
            bundleImages: [newBundle.id: Data([2])])
        bundleImageIds.append(newBundle.id)
        XCTAssertEqual(BackupImporter.localOnlyTransactionCount(eventId: nangangId, comparedWith: incoming,
                                                                context: context), 1)

        try BackupImporter.overwriteEvent(with: incoming, eventId: nangangId, incomingQRCodeIds: [helperQR.id],
                                          context: context, now: now, defaults: defaults)

        XCTAssertEqual(try event(nangangId)?.title, "南港改")
        XCTAssertEqual(try event(nangangId)?.updatedAt, t(9))
        XCTAssertNil(try product(oldProductId), "舊商品移除")
        XCTAssertEqual(try product(productId)?.stock, 3, "庫存由寫入的異動重算")
        XCTAssertEqual(try fetch(CDTransactionEntity.self).map(\.id), [sale.id])
        XCTAssertEqual(try fetch(CDInventoryChangeEntity.self).filter { $0.eventId == nangangId }.count, 2)
        XCTAssertEqual(try fetch(CDCategoryEntity.self).filter { $0.eventId == nangangId }.map(\.id), [categoryId])
        XCTAssertNil(BundleImageStore.data(for: oldBundle.id))
        XCTAssertEqual(BundleImageStore.data(for: newBundle.id), Data([2]))

        // 其他場次、收款碼、個人資料不動
        XCTAssertEqual(try event(neihu.id)?.title, "內湖")
        XCTAssertEqual(try event(neihu.id)?.updatedAt, t(3))
        XCTAssertEqual(try product(neihuProduct.id)?.stock, 3)
        XCTAssertEqual(Set(try fetch(CDQRCodeEntity.self).map(\.id)), [localQR.id, helperQR.id])
        XCTAssertEqual(try fetch(CDUserProfileEntity.self).map(\.name), ["我"])

        XCTAssertEqual(PaymentQRCodePreference.lastUsedId(eventId: nangangId, defaults: defaults), helperQR.id)
        XCTAssertEqual(SharedEventRegistry.lastSharedAt(nangangId, defaults: defaults), now)
        XCTAssertFalse(context.hasChanges)
    }

    func testEventOverwriteReplacesDeletedEventToo_77() throws {
        let e = makeEvent(context, title: "南港", deletedAt: t0)
        makeCategory(context, event: e, deletedAt: t0, deletedWithEvent: true)
        try context.save()
        let eventId = e.id
        let incoming = BackupSnapshot(
            manifest: BackupManifest(scope: .event(eventId)),
            events: [EventRecord(id: eventId, updatedAt: t(9), title: "南港", currency: "TWD", dateType: "single",
                                 startDate: t0, createdAt: t0)])

        try BackupImporter.overwriteEvent(with: incoming, eventId: eventId, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDEventEntity.self).count, 1)
        XCTAssertNil(try event(eventId)?.deletedAt)
        XCTAssertTrue(try fetch(CDCategoryEntity.self).isEmpty)
    }

    func testEventOverwriteAddsWhenEventMissing_77b() throws {
        let other = makeEvent(context, title: "內湖")
        try context.save()

        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let c = makeCategory(source, event: e)
        let p = makeProduct(source, category: c)
        makeChange(source, product: p, delta: 4, reason: .purchase)
        let incoming = try export(source, .event(e.id))

        XCTAssertEqual(BackupImporter.localOnlyTransactionCount(eventId: e.id, comparedWith: incoming,
                                                                context: context), 0)
        try BackupImporter.overwriteEvent(with: incoming, eventId: e.id, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)

        XCTAssertEqual(Set(try fetch(CDEventEntity.self).map(\.id)), [other.id, e.id])
        XCTAssertEqual(try product(p.id)?.stock, 4)
        XCTAssertEqual(try product(p.id)?.category.event.id, e.id)
    }

    func testEventOverwriteWithSameFileTwiceIsStable() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, stock: 3)
        makeChange(context, product: p, delta: 4, reason: .purchase)
        let sale = makeTransaction(context, event: e, product: p)
        makeChange(context, product: p, delta: -1, reason: .salesOut, transactionId: sale.id)
        let incoming = try export(context, .event(e.id))
        let eventId = e.id, productId = p.id

        for _ in 0..<2 {
            try BackupImporter.overwriteEvent(with: incoming, eventId: eventId, incomingQRCodeIds: [], context: context,
                                              now: now, defaults: defaults)
        }

        XCTAssertEqual(try fetch(CDEventEntity.self).count, 1)
        XCTAssertEqual(try fetch(CDProductEntity.self).count, 1)
        XCTAssertEqual(try fetch(CDTransactionEntity.self).count, 1)
        XCTAssertEqual(try fetch(CDInventoryChangeEntity.self).count, 2)
        XCTAssertEqual(try product(productId)?.stock, 3)
        XCTAssertEqual(try export(context, .event(eventId)).products, incoming.products)
    }

    func testEventOverwriteRejectsFileWithoutTheEvent() throws {
        let e = makeEvent(context, title: "南港")
        try context.save()
        let empty = BackupSnapshot(manifest: BackupManifest(scope: .event(e.id)))

        XCTAssertThrowsError(try BackupImporter.overwriteEvent(with: empty, eventId: e.id, incomingQRCodeIds: [],
                                                               context: context, now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .eventNotInFile)
        }
        XCTAssertNotNil(try event(e.id), "什麼都不刪")
    }

    func testLocalOnlyTransactionCount_77b() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c)
        let shared = makeTransaction(context, event: e, product: p)
        makeTransaction(context, event: e, product: p)
        makeTransaction(context, event: e, product: p)
        let other = makeEvent(context, title: "內湖")
        makeTransaction(context, event: other, product: makeProduct(context, category: makeCategory(context, event: other)))
        try context.save()

        let incoming = BackupSnapshot(
            manifest: BackupManifest(scope: .event(e.id)),
            transactions: [shared.toModel(), transactionModel(eventId: e.id, productId: p.id)])

        XCTAssertEqual(BackupImporter.localOnlyTransactionCount(eventId: e.id, comparedWith: incoming,
                                                                context: context), 2)
    }

    // MARK: - 合併刪除商品／類別時連帶處理套餐（fix round 1 F1）

    /// B 在 A 刪除之後改過的套餐不會被 A 的刪除帶走；B 勾選刪除成員商品時套餐要一併刪除
    private func bundleOnB(_ mode: BundleMode, productIds: [UUID]) -> BundleModel {
        var bundle = BundleModel(name: "餅乾組", price: 100, mode: mode, productIds: productIds)
        bundle.createdAt = t0
        bundle.updatedAt = t(50)
        return bundle
    }

    /// A 在 t(10) 刪除商品（與套餐）；B 的套餐在那之後改過，所以合併後 B 的套餐勝出、仍未刪除
    private func incomingDeleting(productIds: [UUID], bundleId: UUID, from local: BackupSnapshot) -> BackupSnapshot {
        var incoming = local
        for i in incoming.products.indices where productIds.contains(incoming.products[i].id) {
            incoming.products[i].deletedAt = t(10)
            incoming.products[i].updatedAt = t(10)
        }
        for e in incoming.events.indices {
            for b in incoming.events[e].bundles.indices where incoming.events[e].bundles[b].id == bundleId {
                incoming.events[e].bundles[b].deletedAt = t(10)
                incoming.events[e].bundles[b].updatedAt = t(10)
            }
        }
        return incoming
    }

    func testMergeProductDeletionAlsoDeletesFixedBundle() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let matcha = makeProduct(context, category: c, name: "抹茶")
        let choco = makeProduct(context, category: c, name: "巧克力")
        let bundle = bundleOnB(.fixed, productIds: [matcha.id, choco.id])
        e.bundlesData = try JSONEncoder().encode([bundle])
        saveImage([3], for: bundle.id)
        let local = try export(context)
        let incoming = incomingDeleting(productIds: [matcha.id], bundleId: bundle.id, from: local)

        _ = try merge(incoming)

        XCTAssertEqual(try product(matcha.id)?.deletedAt, now)
        let stored = try XCTUnwrap(event(e.id)).storedBundles.first { $0.id == bundle.id }
        XCTAssertEqual(stored?.deletedAt, now, "成員商品刪除 → 套餐一併刪除")
        XCTAssertTrue(try XCTUnwrap(event(e.id)).activeBundles.isEmpty)
        XCTAssertNil(BundleImageStore.data(for: bundle.id), "一併刪除的套餐照片在存檔後刪除、不被寫回")
    }

    func testMergeCategoryDeletionDeletesComboBelowRequiredCount() throws {
        let e = makeEvent(context, title: "南港")
        let tea = makeCategory(context, event: e, name: "茶")
        let cake = makeCategory(context, event: e, name: "蛋糕", sortOrder: 1)
        let matcha = makeProduct(context, category: tea, name: "抹茶")
        let choco = makeProduct(context, category: cake, name: "巧克力")
        let strawberry = makeProduct(context, category: cake, name: "草莓")
        let combo = bundleOnB(.chooseAny(count: 2), productIds: [matcha.id, choco.id])
        var trimmed = bundleOnB(.chooseAny(count: 1), productIds: [matcha.id, strawberry.id])
        trimmed.name = "任選一"
        e.bundlesData = try JSONEncoder().encode([combo, trimmed])
        let local = try export(context)
        var incoming = incomingDeleting(productIds: [matcha.id], bundleId: combo.id, from: local)
        let i = incoming.categories.firstIndex { $0.id == tea.id }!
        incoming.categories[i].deletedAt = t(10)
        incoming.categories[i].updatedAt = t(10)

        _ = try merge(incoming)

        XCTAssertEqual(try fetch(CDCategoryEntity.self).first { $0.id == tea.id }?.deletedAt, now)
        XCTAssertNotNil(try product(matcha.id)?.deletedAt)
        let active = try XCTUnwrap(event(e.id)).activeBundles
        XCTAssertFalse(active.contains { $0.id == combo.id }, "候選剩 1 個、不足 2 → 組合一併刪除")
        XCTAssertEqual(active.first { $0.id == trimmed.id }?.productIds, [strawberry.id], "候選足夠 → 只拿掉刪除的商品")
    }

    // MARK: - 單一場次覆蓋的收款碼（R14）

    func testEventOverwriteKeepsLocallyDeletedAndNewerQRCodes() throws {
        let e = makeEvent(context, title: "南港")
        let deleted = makeQRCode(context, name: "已刪的碼", deleted: true)
        let newer = makeQRCode(context, name: "新名")
        newer.updatedAt = t(20)
        let older = makeQRCode(context, name: "舊名")
        try context.save()

        var incoming = try export(context, .event(e.id))
        incoming.qrCodes = [
            QRCodeModel(id: deleted.id, name: "已刪的碼", imageData: Data([7]), createdAt: t0, updatedAt: t(9)),
            QRCodeModel(id: newer.id, name: "檔案的舊版", createdAt: t0, updatedAt: t(5)),
            QRCodeModel(id: older.id, name: "檔案的新版", createdAt: t0, updatedAt: t(30)),
        ]

        try BackupImporter.overwriteEvent(with: incoming, eventId: e.id, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)

        let codes = Dictionary(uniqueKeysWithValues: try fetch(CDQRCodeEntity.self).map { ($0.id, $0) })
        XCTAssertNotNil(codes[deleted.id]?.deletedAt, "這台刪掉的收款碼不會被檔案救回")
        XCTAssertEqual(codes[newer.id]?.name, "新名", "這台的版本較新 → 保留")
        XCTAssertEqual(codes[older.id]?.name, "檔案的新版", "檔案的版本較新 → 更新")
    }

    /// R18：單一場次覆蓋帶進來的新收款碼也接在這台的收款碼後面
    func testEventOverwriteAppendsNewQRCodesAfterLocal() throws {
        let e = makeEvent(context, title: "南港")
        makeQRCode(context, name: "我的 0", sortOrder: 0)
        makeQRCode(context, name: "我的 1", sortOrder: 1)
        try context.save()

        var incoming = try export(context, .event(e.id))
        incoming.qrCodes = [
            QRCodeModel(name: "幫手的 0", imageData: Data([1]), sortOrder: 0, createdAt: t0, updatedAt: t0),
            QRCodeModel(name: "幫手的 1", imageData: Data([2]), sortOrder: 1, createdAt: t0, updatedAt: t0),
        ]
        try BackupImporter.overwriteEvent(with: incoming, eventId: e.id, incomingQRCodeIds: [], context: context,
                                          now: now, defaults: defaults)

        let order = Dictionary(uniqueKeysWithValues: try fetch(CDQRCodeEntity.self).map { ($0.name, $0.sortOrder) })
        XCTAssertEqual(order, ["我的 0": 0, "我的 1": 1, "幫手的 0": 2, "幫手的 1": 3])
    }

    // MARK: - 失敗

    func testFailureRollsBackEverything_78() throws {
        let keptBundle = BundleModel.fixedMock(name: "原本的套餐")
        let e = makeEvent(context, title: "南港", bundles: [keptBundle])
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, stock: 5)
        makeQRCode(context, name: "我的碼")
        saveImage([1], for: keptBundle.id)
        try context.save()

        // 商品指到不存在的類別：必填的 category relationship 為 nil，存檔驗證失敗
        let newBundle = BundleModel.fixedMock(name: "新套餐")
        bundleImageIds.append(newBundle.id)
        var broken = try export(context)
        broken.events.append(EventRecord(id: UUID(), updatedAt: t0, title: "壞", currency: "TWD",
                                         dateType: "single", startDate: t0, createdAt: t0, bundles: [newBundle]))
        let brokenEventId = broken.events.last!.id
        broken.products.append(ProductRecord(id: UUID(), updatedAt: t0, name: "孤兒", categoryId: UUID(),
                                             eventId: brokenEventId, price: 1, createdAt: t0))
        broken.bundleImages = [newBundle.id: Data([2])]
        broken.manifest.scope = .event(brokenEventId)

        let noNotification = expectation(forNotification: .localDataDidChange, object: nil)
        noNotification.isInverted = true

        func assertUnchanged(_ label: String) throws {
            XCTAssertFalse(context.hasChanges, label)
            XCTAssertEqual(try fetch(CDEventEntity.self).map(\.id), [e.id], label)
            XCTAssertEqual(try product(p.id)?.stock, 5, label)
            XCTAssertEqual(try fetch(CDQRCodeEntity.self).map(\.name), ["我的碼"], label)
            let persisted = container.newBackgroundContext()
            XCTAssertEqual(try persisted.performAndWait { try fetch(CDEventEntity.self, persisted).count }, 1, label)
            XCTAssertEqual(BundleImageStore.data(for: keptBundle.id), Data([1]), "\(label)：原本的照片沒被刪")
            XCTAssertNil(BundleImageStore.data(for: newBundle.id), "\(label)：新照片沒寫入")
            XCTAssertNil(SharedEventRegistry.lastSharedAt(brokenEventId, defaults: defaults), label)
            XCTAssertNil(AutoBackupScheduler.lastLocalDataChangeAt(defaults: defaults), "\(label)：失敗不算資料變更")
        }

        XCTAssertThrowsError(try BackupImporter.overwrite(with: broken, context: context, now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("overwrite")

        XCTAssertThrowsError(try BackupImporter.overwriteEvent(with: broken, eventId: brokenEventId,
                                                               incomingQRCodeIds: [], context: context,
                                                               now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("overwriteEvent")

        let result = MergeResult(snapshot: broken, deletions: [.event(e.id)], deletedBundleImageIds: [keptBundle.id],
                                 restoreEventIds: [], affectedProductIds: [p.id])
        XCTAssertThrowsError(try BackupImporter.applyMerge(result, incomingScope: .event(brokenEventId),
                                                           incomingQRCodeIds: [], context: context, now: now,
                                                           defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("applyMerge")
        XCTAssertNil(try event(e.id)?.deletedAt)

        wait(for: [noNotification], timeout: 0.2)
    }
}
