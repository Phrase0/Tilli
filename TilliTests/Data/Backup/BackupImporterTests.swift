//
//  BackupImporterTests.swift
//  TilliTests
//
//  匯入寫入：覆蓋（整個 App／單一場次）與合併，一次存檔、失敗全部撤回。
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

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func t(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    // MARK: - Fixtures（直接建 CDxxxEntity）

    @discardableResult
    private func makeEvent(_ ctx: NSManagedObjectContext, id: UUID = UUID(), title: String,
                           deletedAt: Date? = nil,
                           bundles: [BundleModel] = [], discounts: [DiscountModel] = []) -> CDEventEntity {
        let e = CDEventEntity(context: ctx)
        e.id = id
        e.title = title
        e.startDate = t0
        e.endDate = t(86_400)
        e.dateType = EventDateType.multi.rawValue
        e.createdAt = t0
        e.currency = "TWD"
        e.discountsData = try? JSONEncoder().encode(discounts)
        e.deletedAt = deletedAt
        e.insertBundles(bundles)
        return e
    }

    @discardableResult
    private func makeCategory(_ ctx: NSManagedObjectContext, event: CDEventEntity, name: String = "甜點",
                              sortOrder: Int16 = 0, deletedAt: Date? = nil,
                              deletedWithEvent: Bool = false) -> CDCategoryEntity {
        let c = CDCategoryEntity(context: ctx)
        c.id = UUID()
        c.name = name
        c.isDisabled = false
        c.sortOrder = sortOrder
        c.eventId = event.id
        c.deletedAt = deletedAt
        c.deletedWithEvent = deletedWithEvent
        return c
    }

    @discardableResult
    private func makeProduct(_ ctx: NSManagedObjectContext, category: CDCategoryEntity, name: String = "抹茶大福",
                             price: Decimal = 70, stock: Int32 = 0,
                             deletedAt: Date? = nil, deletedWithEvent: Bool = false) -> CDProductEntity {
        let p = CDProductEntity(context: ctx)
        p.id = UUID()
        p.eventId = category.eventId!
        p.name = name
        p.price = NSDecimalNumber(decimal: price)
        p.stock = stock
        p.categoryId = category.id
        p.isDisabled = false
        p.sortOrder = 0
        p.createdAt = t0
        p.deletedAt = deletedAt
        p.deletedWithEvent = deletedWithEvent
        return p
    }

    @discardableResult
    private func makeTransaction(_ ctx: NSManagedObjectContext, event: CDEventEntity, product: CDProductEntity,
                                 quantity: Int = 1, price: Decimal = 70) -> CDTransactionEntity {
        let tx = CDTransactionEntity.make(from: transactionModel(eventId: event.id, productId: product.id, categoryId: product.categoryId,
                                         quantity: quantity, price: price), in: ctx)
        tx.eventId = event.id
        return tx
    }

    @discardableResult
    private func makeChange(_ ctx: NSManagedObjectContext, product: CDProductEntity, delta: Int,
                            reason: InventoryChangeReason, transactionId: UUID? = nil) -> CDInventoryChangeEntity {
        let c = CDInventoryChangeEntity.make(from: InventoryChangeModel(productId: product.id, change: delta, reason: reason,
                                            transactionId: transactionId, timestamp: t(5),
                                            eventId: product.eventId), in: ctx)
        c.eventId = product.eventId
        c.productId = product.id
        return c
    }

    @discardableResult
    private func makeQRCode(_ ctx: NSManagedObjectContext, name: String, sortOrder: Int16 = 0,
                            deleted: Bool = false) -> CDQRCodeEntity {
        let qr = CDQRCodeEntity.make(from: QRCodeModel(name: name, imageData: deleted ? nil : Data([7]),
                                                       sortOrder: Int(sortOrder), createdAt: t0), in: ctx)
        qr.deletedAt = deleted ? t0 : nil
        return qr
    }

    private func transactionModel(id: UUID = UUID(), eventId: UUID, productId: UUID, categoryId: UUID = UUID(),
                                  quantity: Int = 1, price: Decimal = 70) -> TransactionModel {
        let item = SummaryItemModel.mock(productId: productId, name: "抹茶大福", price: price, categoryId: categoryId,
                                         quantity: quantity, timestamp: t(5))
        return TransactionModel.mock(id: id, eventId: eventId, eventTitle: "南港", items: [item],
                                     totalAmount: MoneyHelper.multiply(price, Decimal(quantity)), timestamp: t(5))
    }

    /// 套餐照片寫進 `CDBundleEntity.imageData`（不存檔）
    private func saveImage(_ bytes: [UInt8], for bundleId: UUID, in ctx: NSManagedObjectContext? = nil) {
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", bundleId as CVarArg)
        let entity = try? (ctx ?? context).fetch(request).first
        XCTAssertNotNil(entity, "套餐要先建好")
        entity?.imageData = Data(bytes)
    }

    /// 檔案裡的套餐（照片在 record 內）
    private func bundleRecord(_ model: BundleModel, eventId: UUID, image: [UInt8]? = nil) -> BundleRecord {
        var record = BundleRecord(model, eventId: eventId)
        record.imageData = image.map { Data($0) }
        return record
    }

    /// 這台存著的套餐照片（找不到套餐或沒有照片為 nil）
    private func storedImage(_ bundleId: UUID) throws -> Data? {
        let request: NSFetchRequest<CDBundleEntity> = CDBundleEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", bundleId as CVarArg)
        return try context.fetch(request).first?.imageData
    }

    private func export(_ ctx: NSManagedObjectContext, _ scope: BackupScope = .full,
                        qr: [UUID] = []) throws -> BackupSnapshot {
        if ctx.hasChanges { try ctx.save() }
        return try BackupExporter(context: ctx).snapshot(scope: scope, qrCodeIds: qr, deviceName: "我的 iPhone",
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

    /// 單一場次合併進 `context`
    private func merge(_ incoming: BackupSnapshot, eventId: UUID, qrIds: [UUID] = []) throws -> MergeReport {
        try BackupImporter(context: context).mergeEvent(with: incoming, eventId: eventId, incomingQRCodeIds: qrIds,
                                                        now: now, defaults: defaults)
    }

    /// 把檔案改成另一台（擁有者）匯出的：manifest 與場次的擁有者都是 `device`
    private func fromOwner(_ s: BackupSnapshot, device: UUID, since: Date? = nil) -> BackupSnapshot {
        var copy = s
        copy.manifest.deviceId = device
        for i in copy.events.indices {
            copy.events[i].owner = Ownership(deviceId: device, deviceName: "老闆", since: since ?? t0)
        }
        return copy
    }

    /// 永久刪除紀錄（場次已硬刪除，只剩 id 與時間）
    @discardableResult
    private func makePurgedRecord(_ ctx: NSManagedObjectContext, id: UUID = UUID(), at date: Date) -> CDPurgedEventEntity {
        let record = CDPurgedEventEntity(context: ctx)
        record.id = id
        record.purgedAt = date
        return record
    }

    /// 每種 entity、每個欄位（含 tombstone、永久刪除紀錄、套餐照片）都有值的完整資料
    private func populateEverything(_ ctx: NSManagedObjectContext) {
        let deletedBundle = BundleModel.fixedMock(name: "第二個套餐", price: 50)
        let deletedDiscount = DiscountModel.amount(5)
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
        let void = CDTransactionVoidEntity.make(from: TransactionVoidModel(id: UUID(), transactionId: tx.id, eventId: alive.id, voidedAt: t(6),
                                               reason: .returned, note: "備註", restocked: true,
                                               deviceName: "iPhone A"), in: ctx)
        let change = makeChange(ctx, product: p, delta: 1, reason: .voidRestock, transactionId: tx.id)
        change.voidId = void.id
        change.bundleName = "套餐"

        let deleted = makeEvent(ctx, title: "已刪除", deletedAt: t0)
        deleted.createdAt = t(1)
        let deletedCategory = makeCategory(ctx, event: deleted, sortOrder: 2, deletedAt: t0, deletedWithEvent: true)
        makeProduct(ctx, category: deletedCategory, deletedAt: t0, deletedWithEvent: true)
        makePurgedRecord(ctx, at: t(2))

        makeQRCode(ctx, name: "活", sortOrder: 0)
        makeQRCode(ctx, name: "刪", sortOrder: 1, deleted: true)
        saveImage([1, 2, 3], for: bundle.id, in: ctx)
        saveImage([4], for: deletedBundle.id, in: ctx)
    }

    // MARK: - 覆蓋（整個 App）

    func testOverwriteRoundTripIsIdentical() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        populateEverything(source)
        let file = try BackupCodec.encode(export(source))
        let incoming = try BackupCodec.decode(file)

        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        var again = try export(context)
        again.manifest = incoming.manifest
        XCTAssertEqual(again, incoming)
        XCTAssertFalse(context.hasChanges)
    }

    /// 以前的備份檔有個人資料：忽略那一段，其他資料照常還原
    func testImportIgnoresLegacyProfileField() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let event = makeEvent(source, title: "南港")
        makeProduct(source, category: makeCategory(source, event: event))
        var json = try XCTUnwrap(try JSONSerialization.jsonObject(with: BackupCodec.encode(export(source))) as? [String: Any])
        json["profile"] = ["id": UUID().uuidString, "name": "舊的我"]
        let legacy = try BackupCodec.decode(try JSONSerialization.data(withJSONObject: json))

        try BackupImporter(context: context).overwrite(with: legacy, now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.title), ["南港"])
        XCTAssertEqual(try fetch(CDProductEntity.self).count, 1)
    }

    func testOverwriteLeavesNothingFromBefore() throws {
        let oldBundle = BundleModel.fixedMock(name: "舊套餐")
        let old = makeEvent(context, title: "舊場次", bundles: [oldBundle])
        let oldCategory = makeCategory(context, event: old, name: "舊刪除", deletedAt: t0)
        makeProduct(context, category: oldCategory, deletedAt: t0)
        makeEvent(context, title: "舊 tombstone", deletedAt: t0)
        makeQRCode(context, name: "舊碼")
        saveImage([9], for: oldBundle.id)
        try context.save()

        let source = TestStore.makeInMemoryContainer().viewContext
        let newEvent = makeEvent(source, title: "新場次")
        makeCategory(source, event: newEvent, name: "新類別")
        let incoming = try export(source)

        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.title), ["新場次"])
        XCTAssertEqual(try fetch(CDCategoryEntity.self).map(\.name), ["新類別"])
        XCTAssertTrue(try fetch(CDProductEntity.self).isEmpty)
        XCTAssertTrue(try fetch(CDQRCodeEntity.self).isEmpty)
        XCTAssertNil(try storedImage(oldBundle.id), "舊的套餐與照片已刪除")
    }

    func testOverwriteReplacesPurgedRecordsWithTheBackups() throws {
        makePurgedRecord(context, at: t0)
        try context.save()
        let source = TestStore.makeInMemoryContainer().viewContext
        makeEvent(source, title: "備份裡的場次")
        let inBackup = makePurgedRecord(source, at: t(5))
        let incoming = try export(source)

        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDPurgedEventEntity.self).map(\.id), [inBackup.id], "永久刪除紀錄以備份為準")
        XCTAssertEqual(try fetch(CDPurgedEventEntity.self).map(\.purgedAt), [t(5)])
    }

    func testOverwriteClearsThisDevicesRecordsOfEventsNotInTheBackup() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let kept = makeEvent(source, title: "備份裡的場次")
        let incoming = try export(source)
        let keptId = kept.id
        let goneId = makeEvent(context, title: "這台才有").id
        _ = makeEvent(context, id: keptId, title: "備份裡的場次")
        try context.save()
        for id in [goneId, keptId] {
            PaymentQRCodePreference.setLastUsed(UUID(), eventId: id, defaults: defaults)
            SharedEventRegistry.markShared(id, at: now, defaults: defaults)
        }

        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        XCTAssertNil(PaymentQRCodePreference.lastUsedId(eventId: goneId, defaults: defaults))
        XCTAssertNil(SharedEventRegistry.lastSharedAt(goneId, defaults: defaults))
        XCTAssertNotNil(PaymentQRCodePreference.lastUsedId(eventId: keptId, defaults: defaults), "備份裡還有的場次不動")
        XCTAssertNotNil(SharedEventRegistry.lastSharedAt(keptId, defaults: defaults))
    }

    func testOverwriteBringsBackEventsThisDevicePurgedAfterTheBackup() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let incoming = try export(source)
        makePurgedRecord(context, id: e.id, at: t(5))
        try context.save()

        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        XCTAssertEqual(try event(e.id)?.title, "南港", "整機還原照備份回來")
        XCTAssertTrue(try fetch(CDPurgedEventEntity.self).isEmpty)
    }

    // MARK: - 已永久刪除的場次（單一場次匯入）

    /// 擁有者另一台匯出的單一場次檔；這台已永久刪除這個場次
    private func purgedEventFile() throws -> (BackupSnapshot, UUID, UUID) {
        let ownerDevice = UUID()
        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let c = makeCategory(source, event: e)
        let p = makeProduct(source, category: c)
        makeTransaction(source, event: e, product: p)
        let file = fromOwner(try export(source, .event(e.id)), device: ownerDevice)
        makePurgedRecord(context, id: e.id, at: t(5))
        try context.save()
        return (file, e.id, ownerDevice)
    }

    func testImportingAPurgedEventIsRefusedUntilConfirmed() throws {
        let (file, eventId, _) = try purgedEventFile()
        let importer = BackupImporter(context: context)
        XCTAssertTrue(importer.isPurged(eventId: eventId))

        XCTAssertThrowsError(try importer.overwriteEvent(with: file, eventId: eventId, incomingQRCodeIds: [],
                                                         now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .eventPurged)
        }
        XCTAssertThrowsError(try merge(file, eventId: eventId)) {
            XCTAssertEqual($0 as? BackupError, .eventPurged)
        }

        XCTAssertNil(try event(eventId), "什麼都不寫")
        XCTAssertTrue(try fetch(CDTransactionEntity.self).isEmpty)
        XCTAssertTrue(importer.isPurged(eventId: eventId), "刪除紀錄還在：下次匯入仍會再問")
        XCTAssertNil(SharedEventRegistry.lastSharedAt(eventId, defaults: defaults))
    }

    /// 手改過或異常的整機備份還原後，同一個場次可能同時有資料和刪除紀錄：場次還在就照一般匯入、不問
    func testEventStillOnThisDeviceIsNotTreatedAsPurged() throws {
        let e = makeEvent(context, title: "南港")
        let file = try export(context, .event(e.id))
        makePurgedRecord(context, id: e.id, at: t(5))
        try context.save()
        let importer = BackupImporter(context: context)

        XCTAssertFalse(importer.isPurged(eventId: e.id))
        XCTAssertNoThrow(try merge(file, eventId: e.id))
        XCTAssertEqual(try event(e.id)?.title, "南港")
    }

    func testReimportingAPurgedEventByMergeRebuildsItFromTheFileOnly() throws {
        let (file, eventId, ownerDevice) = try purgedEventFile()

        let report = try BackupImporter(context: context).mergeEvent(with: file, eventId: eventId, incomingQRCodeIds: [],
                                                                     reimportPurged: true, now: now, defaults: defaults)

        XCTAssertEqual(try event(eventId)?.title, "南港")
        XCTAssertEqual(try event(eventId)?.ownership.deviceId, ownerDevice, "擁有者照檔案")
        XCTAssertEqual(try fetch(CDTransactionEntity.self).count, 1)
        XCTAssertEqual(report.newTransactionCount, 1)
        XCTAssertTrue(try fetch(CDPurgedEventEntity.self).isEmpty, "拿掉刪除紀錄")
        XCTAssertFalse(context.hasChanges)
    }

    func testReimportingAPurgedEventByOverwriteRebuildsItFromTheFileOnly() throws {
        let (file, eventId, ownerDevice) = try purgedEventFile()

        try BackupImporter(context: context).overwriteEvent(with: file, eventId: eventId, incomingQRCodeIds: [],
                                                            reimportPurged: true, now: now, defaults: defaults)

        XCTAssertEqual(try event(eventId)?.ownership.deviceId, ownerDevice, "擁有者照檔案")
        XCTAssertEqual(try fetch(CDTransactionEntity.self).count, 1)
        XCTAssertTrue(try fetch(CDPurgedEventEntity.self).isEmpty, "拿掉刪除紀錄")
    }

    func testOverwriteAllowedWhenDeviceHasData() throws {
        populateEverything(context)
        try context.save()
        let source = TestStore.makeInMemoryContainer().viewContext
        makeEvent(source, title: "備份裡的場次")
        makeQRCode(source, name: "備份碼")
        let incoming = try export(source)

        XCTAssertNoThrow(try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults))

        XCTAssertEqual(try fetch(CDEventEntity.self).map(\.title), ["備份裡的場次"])
        XCTAssertEqual(try fetch(CDQRCodeEntity.self).map(\.name), ["備份碼"])
        XCTAssertTrue(try fetch(CDTransactionEntity.self).isEmpty)
    }

    // MARK: - 合併

    /// 幫手收到擁有者的檔：刪除、改名、復原都直接照擁有者的
    func testMergeAdoptsOwnersSettings() throws {
        let ownerDevice = UUID()
        let e1 = makeEvent(context, title: "E1")
        e1.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        let c1 = makeCategory(context, event: e1)
        let p1 = makeProduct(context, category: c1)
        var incoming = fromOwner(try export(context), device: ownerDevice)
        let i1 = incoming.events.firstIndex { $0.id == e1.id }!
        incoming.events[i1].title = "E1 改"
        incoming.events[i1].deletedAt = t(10)
        let ip = incoming.products.firstIndex { $0.id == p1.id }!
        incoming.products[ip].deletedAt = t(10)

        let report = try merge(incoming, eventId: e1.id)

        XCTAssertEqual(try event(e1.id)?.title, "E1 改")
        XCTAssertEqual(try event(e1.id)?.deletedAt, t(10))
        XCTAssertEqual(try product(p1.id)?.deletedAt, t(10))
        XCTAssertEqual(report.notices, [])
        XCTAssertFalse(context.hasChanges)
    }

    /// 這台是擁有者，幫手傳回的檔改了設定：不採用
    func testMergeKeepsOwnSettingsWhenFileFromHelper() throws {
        let e = makeEvent(context, title: "南港")
        let p = makeProduct(context, category: makeCategory(context, event: e), price: 70)
        var incoming = try export(context, .event(e.id))
        incoming.manifest.deviceId = UUID()
        incoming.products[0].price = 1
        incoming.events[0].title = "亂改"

        _ = try merge(incoming, eventId: e.id)

        XCTAssertEqual(try product(p.id)?.price.decimalValue, 70)
        XCTAssertEqual(try event(e.id)?.title, "南港")
    }

    // MARK: - 合併：套餐

    /// 幫手收到擁有者的檔：檔案沒有的套餐拿掉；檔案沒帶照片的套餐照片清掉（同商品）
    func testAdoptedMergeRemovesMissingBundlesAndClearsPhotoWhenFileHasNone() throws {
        let ownerDevice = UUID()
        let e = makeEvent(context, title: "南港")
        e.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        let kept = BundleModel.fixedMock(name: "留下的套餐")
        let gone = BundleModel.fixedMock(name: "擁有者刪掉的套餐")
        e.insertBundles([kept, gone])
        saveImage([1], for: kept.id)
        try context.save()
        var incoming = fromOwner(try export(context, .event(e.id)), device: ownerDevice)
        incoming.bundles.removeAll { $0.id == gone.id }
        for i in incoming.bundles.indices { incoming.bundles[i].imageData = nil }

        _ = try merge(incoming, eventId: e.id)

        let stored = try XCTUnwrap(event(e.id)).storedBundles(includeDeleted: true)
        XCTAssertEqual(stored.map(\.id), [kept.id], "檔案沒有的套餐拿掉")
        XCTAssertNil(stored.first?.imageData, "檔案沒帶照片時清掉這台的")
        XCTAssertFalse(context.hasChanges)
    }

    /// 幫手自己排過的套餐順序，合併擁有者的新版後保留
    func testLocalBundleOrderSurvivesAdoptedMerge() throws {
        let ownerDevice = UUID()
        let e = makeEvent(context, title: "南港")
        e.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        var first = BundleModel.fixedMock(name: "一")
        first.sortOrder = 0
        var second = BundleModel.fixedMock(name: "二")
        second.sortOrder = 1
        let entities = e.insertBundles([first, second])
        try context.save()
        let incoming = fromOwner(try export(context, .event(e.id)), device: ownerDevice)

        // 這台排成「二、一」
        entities[0].sortOrder = 1
        entities[1].sortOrder = 0
        try context.save()
        OwnershipLocalState.markLocallyOrdered(e.id, defaults: defaults)

        _ = try merge(incoming, eventId: e.id)

        XCTAssertEqual(try XCTUnwrap(event(e.id)).storedBundles().map(\.name), ["二", "一"])
    }

    /// 這台是擁有者，幫手的檔改了套餐：這台的套餐（含照片）不動
    func testNonAdoptedMergeLeavesLocalBundlesAlone() throws {
        let e = makeEvent(context, title: "南港")
        let a = BundleModel.fixedMock(name: "甲")
        let b = BundleModel.fixedMock(name: "乙")
        e.insertBundles([a, b])
        saveImage([5], for: a.id)
        try context.save()
        let before = try e.storedBundles()
        var incoming = try export(context, .event(e.id))
        incoming.manifest.deviceId = UUID()
        incoming.bundles = [BundleRecord(BundleModel.fixedMock(name: "幫手亂加"), eventId: e.id)]

        _ = try merge(incoming, eventId: e.id)

        XCTAssertEqual(try XCTUnwrap(event(e.id)).storedBundles(includeDeleted: true), before)
    }

    /// 匯出 → 編碼 → 解碼 → 整個 App 覆蓋：套餐每個欄位（含照片、跟著場次刪除的狀態）都原樣寫回
    func testBackupRoundTripKeepsBundlesAndImages() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        var set = BundleModel.fixedMock(name: "套餐", price: 100)
        set.sortOrder = 2
        set.isDisabled = true
        set.imageUpdatedAt = t(7)
        let combo = BundleModel.comboMock(name: "任選", count: 2)
        let alive = makeEvent(source, title: "南港", bundles: [set, combo])
        let removed = makeEvent(source, title: "已刪除", deletedAt: t(9))
        let removedBundle = BundleModel.fixedMock(name: "跟著場次刪除")
        removed.insertBundles([removedBundle])
        saveImage([1, 2, 3], for: set.id, in: source)
        saveImage([4], for: removedBundle.id, in: source)
        try source.save()
        let expected = try fetch(CDBundleEntity.self, source)
            .map { BackupExporter.bundleRecord($0) }.sorted { $0.name < $1.name }

        let incoming = try BackupCodec.decode(try BackupCodec.encode(export(source)))
        XCTAssertEqual(incoming.bundles.count, 3)
        try BackupImporter(context: context).overwrite(with: incoming, now: now, defaults: defaults)

        let stored = try fetch(CDBundleEntity.self).map { BackupExporter.bundleRecord($0) }.sorted { $0.name < $1.name }
        XCTAssertEqual(stored, expected)
        XCTAssertEqual(try storedImage(set.id), Data([1, 2, 3]))
        XCTAssertNil(try storedImage(combo.id))
        let restored = try XCTUnwrap(stored.first { $0.id == removedBundle.id })
        XCTAssertEqual(restored.eventId, removed.id)
        XCTAssertEqual(restored.deletedAt, t(9))
        XCTAssertTrue(restored.deletedWithEvent)
        XCTAssertEqual(try XCTUnwrap(event(alive.id)).storedBundles().map(\.id), [combo.id, set.id])
    }

    /// 套餐是場次設定：合併時跟著擁有者（採用的一邊整份寫入，含照片）；交易兩個方向都取聯集
    func testMergeImportBundlesFollowOwner() throws {
        let ownerDevice = UUID()
        // 幫手這台：場次屬於擁有者
        let e = makeEvent(context, title: "南港")
        e.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        let p = makeProduct(context, category: makeCategory(context, event: e))
        let original = BundleModel.fixedMock(name: "原本的套餐")
        e.insertBundles([original])
        saveImage([1], for: original.id)
        let helperSale = makeTransaction(context, event: e, product: p)
        try context.save()

        // 擁有者的檔：改了套餐名稱與照片、新增一個套餐，另有一筆擁有者的交易
        var fromOwnerFile = fromOwner(try export(context, .event(e.id)), device: ownerDevice)
        fromOwnerFile.transactions = [transactionModel(eventId: e.id, productId: p.id, categoryId: p.categoryId)]
        fromOwnerFile.inventoryChanges = []
        let i = fromOwnerFile.bundles.firstIndex { $0.id == original.id }!
        fromOwnerFile.bundles[i].name = "擁有者改名"
        fromOwnerFile.bundles[i].imageData = Data([2])
        let added = BundleModel.fixedMock(name: "擁有者新增")
        fromOwnerFile.bundles.append(bundleRecord(added, eventId: e.id, image: [3]))
        let ownerSaleId = fromOwnerFile.transactions[0].id

        let report = try merge(fromOwnerFile, eventId: e.id)

        let stored = try XCTUnwrap(event(e.id)).storedBundles(includeDeleted: true)
        XCTAssertEqual(Set(stored.map(\.name)), ["擁有者改名", "擁有者新增"], "採用擁有者的套餐")
        XCTAssertEqual(try storedImage(original.id), Data([2]))
        XCTAssertEqual(try storedImage(added.id), Data([3]))
        XCTAssertEqual(report.newTransactionCount, 1)
        XCTAssertEqual(Set(try fetch(CDTransactionEntity.self).map(\.id)), [helperSale.id, ownerSaleId], "交易取聯集")

        // 反過來：擁有者這台收到幫手的檔，幫手改的套餐不採用，交易照樣併入
        e.ownership = Ownership(deviceId: DeviceIdentity.current, deviceName: "我", since: t0)
        try context.save()
        let before = try XCTUnwrap(event(e.id)).storedBundles(includeDeleted: true)
        var fromHelperFile = try export(context, .event(e.id))
        fromHelperFile.manifest.deviceId = UUID()
        fromHelperFile.bundles = [bundleRecord(BundleModel.fixedMock(name: "幫手亂加"), eventId: e.id, image: [9])]
        let helperSale2 = transactionModel(eventId: e.id, productId: p.id, categoryId: p.categoryId)
        fromHelperFile.transactions.append(helperSale2)

        let back = try merge(fromHelperFile, eventId: e.id)

        XCTAssertEqual(try XCTUnwrap(event(e.id)).storedBundles(includeDeleted: true), before, "套餐維持擁有者這台的")
        XCTAssertEqual(back.newTransactionCount, 1)
        XCTAssertTrue(try fetch(CDTransactionEntity.self).contains { $0.id == helperSale2.id })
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

        let report = try merge(incoming, eventId: e.id)

        XCTAssertEqual(try product(p.id)?.stock, -2)
        XCTAssertEqual(report.oversold, [OversoldItem(eventName: "南港", productName: "抹茶大福", count: 2)])
    }

    /// 幫手把收銀的交易（含折扣、電子支付、作廢與回流）傳回主機合併後：報表、庫存與三份 Excel 都要算進去
    @MainActor
    func testHelperFileMergedIntoOwnerShowsInReportsAndExports() async throws {
        // 主機：一個商品、兩筆現金交易（A、B）
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, name: "抹茶大福", price: 70, stock: 17)
        makeChange(context, product: p, delta: 20, reason: .purchase)
        let txA = makeTransaction(context, event: e, product: p)
        makeChange(context, product: p, delta: -1, reason: .salesOut, transactionId: txA.id)
        let txB = makeTransaction(context, event: e, product: p)
        makeChange(context, product: p, delta: -1, reason: .salesOut, transactionId: txB.id)
        let qr = QRCodeModel(name: "LINE Pay", imageData: Data([1]), sortOrder: 0, createdAt: t0)
        context.performAndWait { _ = CDQRCodeEntity.make(from: qr, in: context) }
        var incoming = try export(context)
        incoming.manifest.deviceId = UUID()   // 這份檔案是幫手匯出的

        // 幫手：h1 電子支付 55 元打九折（客人付 50）、h2 現金後來作廢並回流；另外把主機的 A 作廢（回流）
        let event = EventModel.mock(id: e.id, title: "南港")
        let item = SummaryItemModel.mock(productId: p.id, name: "抹茶大福", price: 55, categoryId: c.id, quantity: 1, timestamp: t(10))
        let discount = DiscountCalculator.applied(for: [.percentage(10)], subtotal: 55, currency: .twd)
        XCTAssertEqual(discount.map(\.amount), [5])
        let h1 = CheckoutRecorder.makeRecord(event: event, items: [item], bundleDeductions: [], appliedDiscounts: discount,
                                             totalAmount: 50, paymentMethod: .ePayment, occurredAt: nil,
                                             paymentQRCode: qr, now: t(10))
        var tx1 = h1.transaction
        tx1.deviceName = "幫手 小美"
        let h2 = CheckoutRecorder.makeRecord(event: event, items: [item], bundleDeductions: [], appliedDiscounts: [],
                                             totalAmount: 55, paymentMethod: .cash, occurredAt: nil, now: t(11))
        var tx2 = h2.transaction
        tx2.deviceName = "幫手 小美"
        let helperChanges = (h1.inventoryChanges + h2.inventoryChanges).map { change -> InventoryChangeModel in
            var copy = change; copy.deviceName = "幫手 小美"; copy.eventId = e.id; return copy
        }
        func voided(_ transaction: TransactionModel, sales: [InventoryChangeModel]) throws -> VoidRecorder.Record {
            let result = VoidRecorder.makeRecord(transaction: transaction, salesChanges: sales, voidIndex: TransactionVoidIndex(voids: []),
                                                 reason: .customerCancelled, note: "點錯", restock: true, now: t(20))
            guard case .success(let record) = result else { throw XCTSkip("void rejected") }
            return record
        }
        let ownerSalesA = [InventoryChangeModel(productId: p.id, change: -1, reason: .salesOut, transactionId: txA.id,
                                                timestamp: t(5), eventId: e.id)]
        let voidA = try voided(transactionModel(id: txA.id, eventId: e.id, productId: p.id, categoryId: c.id), sales: ownerSalesA)
        let voidH2 = try voided(tx2, sales: helperChanges)
        func helperVoid(_ model: TransactionVoidModel) -> TransactionVoidModel {
            TransactionVoidModel(id: model.id, transactionId: model.transactionId, eventId: e.id, voidedAt: model.voidedAt,
                                 reason: model.reason, note: model.note, restocked: model.restocked, deviceName: "幫手 小美")
        }
        incoming.transactions += [tx1, tx2]
        incoming.voids += [helperVoid(voidA.void), helperVoid(voidH2.void)]
        incoming.inventoryChanges += helperChanges.filter { $0.transactionId != nil }
            + (voidA.inventoryChanges + voidH2.inventoryChanges).map { change -> InventoryChangeModel in
                var copy = change; copy.deviceName = "幫手 小美"; copy.eventId = e.id; return copy
            }

        let report = try merge(incoming, eventId: e.id)
        XCTAssertEqual(report.newTransactionCount, 2)

        // 報表：有效交易 = B（70）＋h1（50）；作廢 = A（70）＋h2（55）
        let repositories = (
            EventRepository(container: container), ProductRepository(container: container),
            TransactionRepository(container: container), InventoryChangeRepository(container: container),
            QRCodeRepository(container: container)
        )
        let dataSource = EventDataSource(event: try XCTUnwrap(repositories.0.fetchEvent(by: e.id)))
        dataSource.attach(eventRepository: repositories.0, productRepository: repositories.1, transactionRepository: repositories.2,
                          inventoryChangeRepository: repositories.3, bundleRepository: BundleRepository(container: container),
                          qrCodeRepository: repositories.4)
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        viewModel.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: Date())
        viewModel.reloadAllData()
        await viewModel.waitForPrefetch()
        let sales = try XCTUnwrap(viewModel.salesAnalyticsViewModel.report)
        XCTAssertEqual(sales.count, 2)
        XCTAssertEqual(sales.net, 120)
        XCTAssertEqual(sales.voidCount, 2)
        XCTAssertEqual(sales.voidAmount, 125)
        XCTAssertEqual(sales.payments.first { $0.method == .ePayment }?.name, "LINE Pay")
        // 庫存：進貨 20 − A、B、h1、h2 各 1 ＋ A、h2 作廢回流各 1 = 18
        XCTAssertEqual(try product(p.id)?.stock, 18)

        // 三份 Excel 都含幫手的資料
        func texts(_ tab: ReportsTab, sheet: Int) async throws -> [String] {
            viewModel.selectedTab = tab
            let succeeded = await viewModel.prepareExport()
            XCTAssertTrue(succeeded)
            let url = try XCTUnwrap(viewModel.currentShareItems.first as? URL)
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            return try XLSXTestReader(data: Data(contentsOf: url)).cells(sheet: sheet).values.compactMap(\.text)
        }
        let transactionTexts = try await texts(.transactions, sheet: 1)
        XCTAssertEqual(transactionTexts.filter { $0 == "幫手 小美" }.count, 4, "兩筆交易的收銀裝置＋兩筆作廢的作廢裝置")
        XCTAssertTrue(transactionTexts.contains("LINE Pay"))
        let paymentTexts = try await texts(.analytics, sheet: 1)
        XCTAssertTrue(paymentTexts.contains("LINE Pay"))
        let inventory = InventoryViewModel(dataSource: dataSource)
        inventory.updateAccess(.allowAll)
        inventory.loadData()
        let inventoryExport = await inventory.prepareExport()
        XCTAssertTrue(inventoryExport)
        let inventoryURL = try XCTUnwrap(inventory.currentShareItems.first as? URL)
        addTeardownBlock { try? FileManager.default.removeItem(at: inventoryURL) }
        let inventoryReader = try XLSXTestReader(data: Data(contentsOf: inventoryURL))
        let inventoryTexts = (0..<inventoryReader.sheetNames().count).flatMap { inventoryReader.cells(sheet: $0).values.compactMap(\.text) }
        XCTAssertEqual(inventoryTexts.filter { $0 == InventoryChangeReason.voidRestock.displayName }.count, 2, "幫手作廢的兩筆回流都在庫存異動裡（庫存異動沒有裝置欄）")
    }

    func testMergeReportsPriceMismatchesAfterMerge() throws {
        let e = makeEvent(context, title: "南港")
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, name: "抹茶大福", price: 70)
        makeTransaction(context, event: e, product: p, quantity: 4, price: 60) // B 原本就有的不比
        var incoming = try export(context)

        let i = incoming.products.firstIndex { $0.id == p.id }!
        incoming.products[i].price = 60
        let sold = transactionModel(eventId: e.id, productId: p.id, categoryId: c.id, quantity: 1, price: 60)
        let voided = transactionModel(eventId: e.id, productId: p.id, categoryId: c.id, quantity: 2, price: 60)
        incoming.transactions += [sold, voided]
        incoming.voids.append(TransactionVoidModel(id: UUID(), transactionId: voided.id, eventId: e.id,
                                                   voidedAt: t(8), reason: .other, note: nil, restocked: false))

        let report = try merge(incoming, eventId: e.id)

        XCTAssertEqual(report.priceMismatches, [PriceMismatch(eventName: "南港", productName: "抹茶大福",
                                                              soldPrice: 60, currentPrice: 70, quantity: 1,
                                                              difference: 10, currency: .twd)])
    }

    /// 擁有者改價前賣的交易，幫手合併時不列：幫手不能改價，這些也是擁有者自己的正確交易
    func testHelperMergeDoesNotReportPriceMismatches() throws {
        let ownerDevice = UUID()
        let e = makeEvent(context, title: "南港")
        e.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, name: "抹茶大福", price: 60)
        var incoming = fromOwner(try export(context), device: ownerDevice)
        let i = incoming.products.firstIndex { $0.id == p.id }!
        incoming.products[i].price = 70
        incoming.transactions.append(transactionModel(eventId: e.id, productId: p.id, categoryId: c.id,
                                                      quantity: 3, price: 60))

        let report = try merge(incoming, eventId: e.id)

        XCTAssertEqual(try product(p.id)?.price, 70, "採用擁有者的新價格")
        XCTAssertEqual(report.newTransactionCount, 1)
        XCTAssertEqual(report.priceMismatches, [], "幫手不顯示價格跟目前不同")
    }

    func testEventImportSetsLastUsedQRCode() throws {
        let e = makeEvent(context, title: "南港")
        var incoming = try export(context, .event(e.id))
        let first = QRCodeModel(name: "老闆的碼", sortOrder: 0, createdAt: t0)
        let second = QRCodeModel(name: "另一個碼", sortOrder: 1, createdAt: t0)
        incoming.qrCodes = [first, second]

        _ = try merge(incoming, eventId: e.id, qrIds: [first.id, second.id])

        XCTAssertEqual(PaymentQRCodePreference.lastUsedId(eventId: e.id, defaults: defaults), first.id)
        XCTAssertEqual(Set(try fetch(CDQRCodeEntity.self).map(\.id)), [first.id, second.id])
    }

    func testEventImportMarksEventShared() throws {
        let e = makeEvent(context, title: "南港")
        let incoming = try export(context, .event(e.id))

        _ = try merge(incoming, eventId: e.id)

        XCTAssertEqual(SharedEventRegistry.lastSharedAt(e.id, defaults: defaults), now)
    }

    func testImportPostsLocalDataDidChange() throws {
        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let full = try export(source)
        let single = try export(source, .event(e.id))

        let overwrite = expectation(forNotification: .localDataDidChange, object: nil)
        overwrite.assertForOverFulfill = false
        try BackupImporter(context: context).overwrite(with: full, now: now, defaults: defaults)
        wait(for: [overwrite], timeout: 1)

        let eventOverwrite = expectation(forNotification: .localDataDidChange, object: nil)
        eventOverwrite.assertForOverFulfill = false
        try BackupImporter(context: context).overwriteEvent(with: single, eventId: e.id, incomingQRCodeIds: [],
                                                            now: now, defaults: defaults)
        wait(for: [eventOverwrite], timeout: 1)

        let merged = expectation(forNotification: .localDataDidChange, object: nil)
        merged.assertForOverFulfill = false
        _ = try merge(single, eventId: e.id)
        wait(for: [merged], timeout: 1)
    }

    // MARK: - 覆蓋（單一場次）

    func testEventOverwriteReplacesOnlyThatEvent() throws {
        let oldBundle = BundleModel.fixedMock(name: "舊套餐")
        let nangang = makeEvent(context, title: "南港", bundles: [oldBundle])
        let oldCategory = makeCategory(context, event: nangang)
        let oldProduct = makeProduct(context, category: oldCategory)
        let oldSale = makeTransaction(context, event: nangang, product: oldProduct)
        makeChange(context, product: oldProduct, delta: -1, reason: .salesOut, transactionId: oldSale.id)
        saveImage([1], for: oldBundle.id)

        let neihu = makeEvent(context, title: "內湖")
        let neihuCategory = makeCategory(context, event: neihu)
        let neihuProduct = makeProduct(context, category: neihuCategory, name: "內湖商品", stock: 3)
        let localQR = makeQRCode(context, name: "我的碼")
        try context.save()
        // 覆蓋後舊的 entity 已從 store 移除，先記下 id
        let nangangId = nangang.id, oldProductId = oldProduct.id

        let newBundle = BundleModel.fixedMock(name: "新套餐")
        let categoryId = UUID(), productId = UUID()
        let sale = transactionModel(eventId: nangangId, productId: productId, categoryId: categoryId, quantity: 2)
        let helperQR = QRCodeModel(name: "幫手碼", sortOrder: 0, createdAt: t0)
        let incoming = BackupSnapshot(
            manifest: BackupManifest(scope: .event(nangangId)),
            events: [EventRecord(id: nangangId, title: "南港改", currency: "TWD",
                                 dateType: "single", startDate: t0, createdAt: t0)],
            categories: [CategoryRecord(id: categoryId, name: "飲料", eventId: nangangId)],
            products: [ProductRecord(id: productId, name: "茶", categoryId: categoryId,
                                     eventId: nangangId, price: 50, stock: 99, createdAt: t0)],
            bundles: [bundleRecord(newBundle, eventId: nangangId, image: [2])],
            transactions: [sale],
            inventoryChanges: [
                InventoryChangeModel(productId: productId, change: 5, reason: .purchase, timestamp: t0,
                                     eventId: nangangId),
                InventoryChangeModel(productId: productId, change: -2, reason: .salesOut, transactionId: sale.id,
                                     timestamp: t(5), eventId: nangangId),
            ],
            qrCodes: [helperQR])
        XCTAssertEqual(BackupImporter(context: context).localOnlyTransactionCount(eventId: nangangId, comparedWith: incoming), 1)

        try BackupImporter(context: context).overwriteEvent(with: incoming, eventId: nangangId, incomingQRCodeIds: [helperQR.id], now: now, defaults: defaults)

        XCTAssertEqual(try event(nangangId)?.title, "南港改")
        XCTAssertNil(try product(oldProductId), "舊商品移除")
        XCTAssertEqual(try product(productId)?.stock, 3, "庫存由寫入的異動重算")
        XCTAssertEqual(try fetch(CDTransactionEntity.self).map(\.id), [sale.id])
        XCTAssertEqual(try fetch(CDInventoryChangeEntity.self).filter { $0.eventId == nangangId }.count, 2)
        XCTAssertEqual(try fetch(CDCategoryEntity.self).filter { $0.eventId == nangangId }.map(\.id), [categoryId])
        XCTAssertNil(try storedImage(oldBundle.id))
        XCTAssertEqual(try storedImage(newBundle.id), Data([2]))

        // 其他場次、收款碼不動
        XCTAssertEqual(try event(neihu.id)?.title, "內湖")
        XCTAssertEqual(try product(neihuProduct.id)?.stock, 3)
        XCTAssertEqual(Set(try fetch(CDQRCodeEntity.self).map(\.id)), [localQR.id, helperQR.id])

        XCTAssertEqual(PaymentQRCodePreference.lastUsedId(eventId: nangangId, defaults: defaults), helperQR.id)
        XCTAssertEqual(SharedEventRegistry.lastSharedAt(nangangId, defaults: defaults), now)
        XCTAssertFalse(context.hasChanges)
    }

    func testEventOverwriteReplacesDeletedEventToo() throws {
        let e = makeEvent(context, title: "南港", deletedAt: t0)
        makeCategory(context, event: e, deletedAt: t0, deletedWithEvent: true)
        try context.save()
        let eventId = e.id
        let incoming = BackupSnapshot(
            manifest: BackupManifest(scope: .event(eventId)),
            events: [EventRecord(id: eventId, title: "南港", currency: "TWD", dateType: "single",
                                 startDate: t0, createdAt: t0)])

        try BackupImporter(context: context).overwriteEvent(with: incoming, eventId: eventId, incomingQRCodeIds: [],
                                                            now: now, defaults: defaults)

        XCTAssertEqual(try fetch(CDEventEntity.self).count, 1)
        XCTAssertNil(try event(eventId)?.deletedAt)
        XCTAssertTrue(try fetch(CDCategoryEntity.self).isEmpty)
    }

    func testEventOverwriteAddsWhenEventMissing() throws {
        let other = makeEvent(context, title: "內湖")
        try context.save()

        let source = TestStore.makeInMemoryContainer().viewContext
        let e = makeEvent(source, title: "南港")
        let c = makeCategory(source, event: e)
        let p = makeProduct(source, category: c)
        makeChange(source, product: p, delta: 4, reason: .purchase)
        let incoming = try export(source, .event(e.id))

        XCTAssertEqual(BackupImporter(context: context).localOnlyTransactionCount(eventId: e.id, comparedWith: incoming), 0)
        try BackupImporter(context: context).overwriteEvent(with: incoming, eventId: e.id, incomingQRCodeIds: [],
                                                            now: now, defaults: defaults)

        XCTAssertEqual(Set(try fetch(CDEventEntity.self).map(\.id)), [other.id, e.id])
        XCTAssertEqual(try product(p.id)?.stock, 4)
        XCTAssertEqual(try product(p.id)?.eventId, e.id)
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
            try BackupImporter(context: context).overwriteEvent(with: incoming, eventId: eventId, incomingQRCodeIds: [],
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

        XCTAssertThrowsError(try BackupImporter(context: context).overwriteEvent(with: empty, eventId: e.id, incomingQRCodeIds: [], now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .eventNotInFile)
        }
        XCTAssertNotNil(try event(e.id), "什麼都不刪")
    }

    func testLocalOnlyTransactionCount() throws {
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

        XCTAssertEqual(BackupImporter(context: context).localOnlyTransactionCount(eventId: e.id, comparedWith: incoming), 2)
    }

    // MARK: - 單一場次覆蓋的收款碼

    /// 收款碼跟著擁有者：擁有者匯出的才更新；這台刪掉的再加回來；這台的不刪
    func testEventImportQRCodesFollowOwner() throws {
        let e = makeEvent(context, title: "南港")
        let ownerDevice = UUID()
        let deleted = makeQRCode(context, name: "已刪的碼", deleted: true)
        let fromOwnerCode = makeQRCode(context, name: "老闆的碼")
        fromOwnerCode.ownership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        let mine = makeQRCode(context, name: "我的碼")
        try context.save()

        var incoming = fromOwner(try export(context, .event(e.id)), device: ownerDevice)
        let ownerOwnership = Ownership(deviceId: ownerDevice, deviceName: "老闆", since: t0)
        incoming.qrCodes = [
            QRCodeModel(id: deleted.id, name: "已刪的碼", imageData: Data([7]), createdAt: t0, ownership: ownerOwnership),
            QRCodeModel(id: fromOwnerCode.id, name: "老闆改名", imageData: Data([8]), createdAt: t0, ownership: ownerOwnership),
            QRCodeModel(id: mine.id, name: "被改的我的碼", createdAt: t0,
                        ownership: Ownership(deviceId: DeviceIdentity.current, deviceName: "我", since: t0)),
        ]

        _ = try merge(incoming, eventId: e.id)

        let codes = Dictionary(uniqueKeysWithValues: try fetch(CDQRCodeEntity.self).map { ($0.id, $0) })
        XCTAssertNil(codes[deleted.id]?.deletedAt, "這台刪掉的再加回來")
        XCTAssertEqual(codes[deleted.id]?.imageData, Data([7]))
        XCTAssertEqual(codes[fromOwnerCode.id]?.name, "老闆改名", "擁有者匯出的 → 更新")
        XCTAssertEqual(codes[mine.id]?.name, "我的碼", "這台自己的收款碼不被檔案改")
        XCTAssertEqual(codes.count, 3)
    }

    /// 單一場次覆蓋帶進來的新收款碼也接在這台的收款碼後面
    func testEventOverwriteAppendsNewQRCodesAfterLocal() throws {
        let e = makeEvent(context, title: "南港")
        makeQRCode(context, name: "我的 0", sortOrder: 0)
        makeQRCode(context, name: "我的 1", sortOrder: 1)
        try context.save()

        var incoming = try export(context, .event(e.id))
        incoming.qrCodes = [
            QRCodeModel(name: "幫手的 0", imageData: Data([1]), sortOrder: 0, createdAt: t0),
            QRCodeModel(name: "幫手的 1", imageData: Data([2]), sortOrder: 1, createdAt: t0),
        ]
        try BackupImporter(context: context).overwriteEvent(with: incoming, eventId: e.id, incomingQRCodeIds: [],
                                                            now: now, defaults: defaults)

        let order = Dictionary(uniqueKeysWithValues: try fetch(CDQRCodeEntity.self).map { ($0.name, $0.sortOrder) })
        XCTAssertEqual(order, ["我的 0": 0, "我的 1": 1, "幫手的 0": 2, "幫手的 1": 3])
    }

    // MARK: - 失敗

    func testFailureRollsBackEverything() throws {
        let keptBundle = BundleModel.fixedMock(name: "原本的套餐")
        let e = makeEvent(context, title: "南港", bundles: [keptBundle])
        let c = makeCategory(context, event: e)
        let p = makeProduct(context, category: c, stock: 5)
        makeQRCode(context, name: "我的碼")
        saveImage([1], for: keptBundle.id)
        try context.save()

        // 商品指到不存在的類別：匯入時參照檢查失敗，整份不寫
        let newBundle = BundleModel.fixedMock(name: "新套餐")
        var broken = try export(context)
        broken.events.append(EventRecord(id: UUID(), title: "壞", currency: "TWD",
                                         dateType: "single", startDate: t0, createdAt: t0))
        let brokenEventId = broken.events.last!.id
        broken.bundles.append(bundleRecord(newBundle, eventId: brokenEventId, image: [2]))
        broken.products.append(ProductRecord(id: UUID(), name: "孤兒", categoryId: UUID(),
                                             eventId: brokenEventId, price: 1, createdAt: t0))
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
            XCTAssertEqual(try storedImage(keptBundle.id), Data([1]), "\(label)：原本的照片沒被刪")
            XCTAssertNil(try storedImage(newBundle.id), "\(label)：新照片沒寫入")
            XCTAssertNil(SharedEventRegistry.lastSharedAt(brokenEventId, defaults: defaults), label)
        }

        XCTAssertThrowsError(try BackupImporter(context: context).overwrite(with: broken, now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("overwrite")

        XCTAssertThrowsError(try BackupImporter(context: context).overwriteEvent(with: broken, eventId: brokenEventId,
                                                                                 incomingQRCodeIds: [],
                                                                                 now: now, defaults: defaults)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("overwriteEvent")

        XCTAssertThrowsError(try merge(broken, eventId: brokenEventId)) {
            XCTAssertEqual($0 as? BackupError, .writeFailed)
        }
        try assertUnchanged("mergeEvent")

        wait(for: [noNotification], timeout: 0.2)
    }
}
