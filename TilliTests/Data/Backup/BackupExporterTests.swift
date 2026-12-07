//
//  BackupExporterTests.swift
//  TilliTests
//
//  備份匯出：整個 App／單一場次的範圍，以及「每個 CoreData 欄位都有被備份」的覆蓋檢查。
//

import XCTest
import CoreData
@testable import Tilli

final class BackupExporterTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private struct Fixture {
        var event: CDEventEntity
        var category: CDCategoryEntity
        var product: CDProductEntity
        var transaction: CDTransactionEntity
        var void: CDTransactionVoidEntity
        var change: CDInventoryChangeEntity
        var bundleId: UUID
    }

    /// 每個 entity 的每個欄位（含 optional）都填值
    @discardableResult
    private func makeEventWithLedger(title: String, imageBytes: [UInt8] = [1, 2, 3]) -> Fixture {
        let bundle = BundleModel(name: "套餐", price: 100, mode: .fixed, productIds: [UUID()],
                                 createdAt: now, imageUpdatedAt: now)
        let deletedBundle = BundleModel(name: "第二個套餐", price: 50, mode: .chooseAny(count: 1), productIds: [UUID()],
                                        createdAt: now, imageUpdatedAt: now)
        let deletedDiscount = DiscountModel(type: .amount, value: 5)

        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = now
        event.endDate = now.addingTimeInterval(3600)
        event.dateType = EventDateType.multi.rawValue
        event.createdAt = now
        event.currency = "TWD"
        let bundleEntities = event.insertBundles([bundle, deletedBundle])
        event.discountsData = try? JSONEncoder().encode([DiscountModel(type: .percentage, value: 10), deletedDiscount])
        event.deletedAt = now

        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "類別"
        category.isDisabled = true
        category.sortOrder = 2
        category.eventId = event.id
        category.deletedAt = now
        category.deletedWithEvent = true

        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = "商品"
        product.price = NSDecimalNumber(value: 35)
        product.stock = 7
        product.categoryId = category.id
        product.isDisabled = true
        product.sortOrder = 3
        product.createdAt = now
        product.imageData = Data(imageBytes)
        product.deletedAt = now
        product.deletedWithEvent = true

        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(value: 35)
        transaction.paymentMethod = PaymentMethod.ePayment.rawValue
        transaction.timestamp = now
        transaction.occurredAt = now
        transaction.items = [.mock(productId: product.id, categoryId: category.id, quantity: 1)]
        transaction.appliedDiscountsData = try? JSONEncoder().encode([AppliedDiscount.mock()])
        transaction.deviceName = "iPhone A"
        transaction.paymentQRCodeId = UUID()
        transaction.paymentQRCodeName = "碼"

        let void = CDTransactionVoidEntity(context: context)
        void.id = UUID()
        void.transactionId = transaction.id
        void.eventId = event.id
        void.voidedAt = now
        void.reason = VoidReason.returned.rawValue
        void.note = "備註"
        void.restocked = true
        void.deviceName = "iPhone A"

        let change = CDInventoryChangeEntity(context: context)
        change.id = UUID()
        change.productId = product.id
        change.change = 5
        change.reason = InventoryChangeReason.purchase.rawValue
        change.customReason = "自訂"
        change.transactionId = transaction.id
        change.timestamp = now
        change.bundleName = "套餐"
        change.eventId = event.id
        change.deviceName = "iPhone A"
        change.voidId = void.id

        bundleEntities[0].imageData = Data(imageBytes)
        bundleEntities[1].imageData = Data(imageBytes + [9])
        for entity in bundleEntities {
            entity.deletedAt = now
            entity.deletedWithEvent = true
        }
        return Fixture(event: event, category: category, product: product, transaction: transaction,
                       void: void, change: change, bundleId: bundle.id)
    }

    @discardableResult
    private func makeQRCode(name: String, sortOrder: Int16, deleted: Bool = false) -> CDQRCodeEntity {
        let qr = CDQRCodeEntity(context: context)
        qr.id = UUID()
        qr.name = name
        qr.imageData = Data([7, 7])
        qr.sortOrder = sortOrder
        qr.createdAt = now
        qr.deletedAt = deleted ? now : nil
        return qr
    }

    private func makeProfile() {
        let p = CDUserProfileEntity(context: context)
        p.id = UUID()
        p.name = "我"
        p.imageData = Data([5])
    }

    private func snapshot(_ scope: BackupScope, qr: [UUID] = []) throws -> BackupSnapshot {
        try context.save()
        return try BackupExporter(context: context).snapshot(scope: scope, qrCodeIds: qr,
                                                             deviceName: "我的 iPhone", appVersion: "1.0", now: now)
    }

    // MARK: - Tests

    func testFullSnapshotIncludesDeletedAndAllImages() throws {
        let a = makeEventWithLedger(title: "A")
        let b = makeEventWithLedger(title: "B")
        makeQRCode(name: "活", sortOrder: 0)
        makeQRCode(name: "刪", sortOrder: 1, deleted: true)
        makeProfile()
        let purged = CDPurgedEventEntity(context: context)
        purged.id = UUID()
        purged.purgedAt = now

        let s = try snapshot(.full)

        XCTAssertEqual(Set(s.events.map(\.id)), [a.event.id, b.event.id])
        XCTAssertEqual(s.bundles.filter { $0.eventId == a.event.id }.count, 2, "含跟著場次刪除的套餐")
        XCTAssertEqual(s.events.first { $0.id == a.event.id }?.discounts.count, 2, "含已刪除的折扣")
        XCTAssertEqual(s.purgedEvents, [PurgedEventRecord(id: purged.id, purgedAt: now)], "整個 App 的備份帶永久刪除紀錄")
        XCTAssertEqual(s.categories.count, 2)
        XCTAssertEqual(s.products.count, 2)
        XCTAssertNotNil(s.products.first?.deletedAt)
        XCTAssertEqual(s.transactions.count, 2)
        XCTAssertEqual(s.voids.count, 2)
        XCTAssertEqual(s.inventoryChanges.count, 2)
        XCTAssertEqual(s.qrCodes.map(\.name), ["活", "刪"])
        XCTAssertNotNil(s.qrCodes.last?.deletedAt)
        XCTAssertEqual(s.profile?.name, "我")
        XCTAssertEqual(s.bundles.compactMap(\.imageData).count, 4, "兩個場次各兩張（含已刪除套餐）")
        XCTAssertEqual(s.bundles.first { $0.id == a.bundleId }?.imageData, Data([1, 2, 3]))
    }

    func testEventSnapshotContainsOnlyThatEventAndItsLedger() throws {
        let a = makeEventWithLedger(title: "A")
        let b = makeEventWithLedger(title: "B", imageBytes: [8])
        makeProfile()
        let purged = CDPurgedEventEntity(context: context)
        purged.id = UUID()
        purged.purgedAt = now

        let s = try snapshot(.event(a.event.id))
        XCTAssertTrue(s.purgedEvents.isEmpty, "單一場次檔不帶永久刪除紀錄")

        XCTAssertEqual(s.events.map(\.id), [a.event.id])
        XCTAssertEqual(s.categories.map(\.id), [a.category.id])
        XCTAssertEqual(s.products.map(\.id), [a.product.id])
        XCTAssertEqual(s.transactions.map(\.id), [a.transaction.id])
        XCTAssertEqual(s.voids.map(\.id), [a.void.id])
        XCTAssertEqual(s.inventoryChanges.map(\.id), [a.change.id])
        XCTAssertEqual(s.bundles.map(\.eventId), [a.event.id, a.event.id])
        XCTAssertNil(s.bundles.first { $0.id == b.bundleId })
        XCTAssertNil(s.profile)
    }

    /// 單獨刪除的套餐不備份；未刪除的與跟著場次刪除的都帶（照片在 record 內）
    func testIndividuallyDeletedBundleIsNotExported() throws {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "南港"
        event.startDate = now
        event.createdAt = now
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        let kept = BundleModel(name: "留著", price: 100, mode: .fixed, productIds: [], imageData: Data([1]))
        let removed = BundleModel(name: "單獨刪除", price: 50, mode: .fixed, productIds: [])
        let entities = event.insertBundles([kept, removed])
        entities[1].deletedAt = now

        let s = try snapshot(.event(event.id))

        XCTAssertEqual(s.bundles.map(\.id), [kept.id])
        XCTAssertEqual(s.bundles.first?.imageData, Data([1]))
        XCTAssertEqual(s.bundles.first?.eventId, event.id)
    }

    func testEventSnapshotIncludesSelectedQRCodesInOrder() throws {
        let a = makeEventWithLedger(title: "A")
        let qrA = makeQRCode(name: "A", sortOrder: 0)
        makeQRCode(name: "B", sortOrder: 1)
        let qrC = makeQRCode(name: "C", sortOrder: 2)

        let s = try snapshot(.event(a.event.id), qr: [qrC.id, qrA.id, UUID()])

        XCTAssertEqual(s.qrCodes.map(\.id), [qrC.id, qrA.id], "依傳入順序，不存在的略過")
    }

    func testEventSnapshotWithNoQRCodes() throws {
        let a = makeEventWithLedger(title: "A")
        makeQRCode(name: "A", sortOrder: 0)

        let s = try snapshot(.event(a.event.id), qr: [])

        XCTAssertTrue(s.qrCodes.isEmpty)
    }

    func testManifest() throws {
        let a = makeEventWithLedger(title: "A")

        let full = try snapshot(.full)
        let single = try snapshot(.event(a.event.id))

        XCTAssertEqual(full.manifest.scope, .full)
        XCTAssertEqual(single.manifest.scope, .event(a.event.id))
        XCTAssertEqual(full.manifest.deviceName, "我的 iPhone")
        XCTAssertEqual(full.manifest.appVersion, "1.0")
        XCTAssertEqual(full.manifest.formatVersion, BackupCodec.currentFormatVersion)
        XCTAssertEqual(full.manifest.createdAt, now)
    }

    func testExportSurvivesCodecRoundTrip() throws {
        makeEventWithLedger(title: "A")
        makeQRCode(name: "A", sortOrder: 0)
        makeProfile()

        let s = try snapshot(.full)
        let decoded = try BackupCodec.decode(try BackupCodec.encode(s))

        XCTAssertEqual(decoded.events.map(\.id), s.events.map(\.id))
        XCTAssertEqual(decoded.transactions.map(\.id), s.transactions.map(\.id))
        XCTAssertEqual(decoded.bundles, s.bundles)
    }

    /// 走真正的 managedObjectModel：每個 entity 的每個 attribute 都要在對應 record 的 JSON 裡有同名 key。
    /// 之後新增欄位卻沒進備份，這裡會失敗。
    func testEveryCoreDataAttributeIsCoveredByBackup() throws {
        makeEventWithLedger(title: "A")
        makeQRCode(name: "A", sortOrder: 0, deleted: true)
        makeProfile()
        let purged = CDPurgedEventEntity(context: context)
        purged.id = UUID()
        purged.purgedAt = now
        let s = try snapshot(.full)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: BackupCodec.encode(s)) as? [String: Any])

        // entity → (JSON 區塊, CoreData 以 JSON 存放的欄位 → record 上的 key)
        let mapping: [String: (section: String, renamed: [String: String])] = [
            "CDEventEntity": ("events", ["discountsData": "discounts",
                                         "ownerDeviceId": "owner", "ownerDeviceName": "owner", "ownerSince": "owner"]),
            "CDCategoryEntity": ("categories", [:]),
            "CDProductEntity": ("products", [:]),
            "CDBundleEntity": ("bundles", ["productIdsData": "productIds"]),
            "CDTransactionEntity": ("transactions", ["itemsData": "items", "appliedDiscountsData": "appliedDiscounts"]),
            "CDTransactionVoidEntity": ("voids", [:]),
            "CDInventoryChangeEntity": ("inventoryChanges", [:]),
            "CDQRCodeEntity": ("qrCodes", ["ownerDeviceId": "ownership", "ownerDeviceName": "ownership",
                                           "ownerSince": "ownership"]),
            "CDUserProfileEntity": ("profile", [:]),
            "CDPurgedEventEntity": ("purgedEvents", [:]),
        ]
        let derived: Set<String> = []

        let model = container.managedObjectModel
        var missing: [String] = []
        for entity in model.entities {
            guard let name = entity.name else { continue }
            guard let map = mapping[name] else {
                missing.append("\(name)（entity 沒有對照）")
                continue
            }
            let record: [String: Any]
            if let dict = json[map.section] as? [String: Any] {
                record = dict
            } else if let first = (json[map.section] as? [[String: Any]])?.first {
                record = first
            } else {
                missing.append("\(name)（備份裡沒有 \(map.section) 資料）")
                continue
            }
            for attribute in entity.attributesByName.keys.sorted() {
                if derived.contains("\(name).\(attribute)") { continue }
                let key = map.renamed[attribute] ?? attribute
                if record[key] == nil { missing.append("\(name).\(attribute)") }
            }
        }
        XCTAssertTrue(missing.isEmpty, "備份漏掉這些欄位：\(missing.joined(separator: ", "))")
    }
}
