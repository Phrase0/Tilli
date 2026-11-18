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
    private var bundleImageIds: [UUID] = []

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() {
        for id in bundleImageIds { BundleImageStore.restore(nil, for: id) }
        bundleImageIds = []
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
        let bundle = BundleModel(name: "套餐", price: 100, mode: .fixed, productIds: [],
                                 imageUpdatedAt: now)
        var deletedBundle = BundleModel(name: "已刪套餐", price: 50, mode: .chooseAny(count: 1), productIds: [])
        deletedBundle.deletedAt = now
        var deletedDiscount = DiscountModel(type: .amount, value: 5)
        deletedDiscount.deletedAt = now

        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = now
        event.endDate = now.addingTimeInterval(3600)
        event.dateType = EventDateType.multi.rawValue
        event.createdAt = now
        event.currency = "TWD"
        event.bundlesData = try? JSONEncoder().encode([bundle, deletedBundle])
        event.discountsData = try? JSONEncoder().encode([DiscountModel(type: .percentage, value: 10), deletedDiscount])
        event.updatedAt = now
        event.deletedAt = now
        event.purgedAt = now

        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "類別"
        category.createdAt = now
        category.isDisabled = true
        category.sortOrder = 2
        category.event = event
        category.eventId = event.id
        category.updatedAt = now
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
        product.category = category
        product.updatedAt = now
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
        transaction.event = event
        transaction.deviceName = "iPhone A"
        transaction.paymentQRCodeId = UUID()
        transaction.paymentQRCodeName = "碼"
        transaction.updatedAt = now

        let void = CDTransactionVoidEntity(context: context)
        void.id = UUID()
        void.transactionId = transaction.id
        void.eventId = event.id
        void.voidedAt = now
        void.reason = VoidReason.returned.rawValue
        void.note = "備註"
        void.restocked = true
        void.deviceName = "iPhone A"
        void.updatedAt = now

        let change = CDInventoryChangeEntity(context: context)
        change.id = UUID()
        change.productId = product.id
        change.change = 5
        change.reason = InventoryChangeReason.purchase.rawValue
        change.customReason = "自訂"
        change.transactionId = transaction.id
        change.timestamp = now
        change.bundleId = bundle.id
        change.bundleName = "套餐"
        change.event = event
        change.product = product
        change.eventId = event.id
        change.deviceName = "iPhone A"
        change.voidId = void.id
        change.updatedAt = now

        BundleImageStore.restore(Data(imageBytes), for: bundle.id)
        BundleImageStore.restore(Data(imageBytes + [9]), for: deletedBundle.id)
        bundleImageIds += [bundle.id, deletedBundle.id]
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
        qr.updatedAt = now
        qr.deletedAt = deleted ? now : nil
        return qr
    }

    private func makeProfile() {
        let p = CDUserProfileEntity(context: context)
        p.id = UUID()
        p.name = "我"
        p.imageData = Data([5])
        p.createdAt = now
        p.updatedAt = now
    }

    private func snapshot(_ scope: BackupScope, qr: [UUID] = []) throws -> BackupSnapshot {
        try context.save()
        return try BackupExporter.snapshot(scope: scope, qrCodeIds: qr, context: context,
                                           deviceName: "我的 iPhone", appVersion: "1.0", now: now)
    }

    // MARK: - Tests

    func testFullSnapshotIncludesDeletedAndAllImages() throws {
        let a = makeEventWithLedger(title: "A")
        let b = makeEventWithLedger(title: "B")
        makeQRCode(name: "活", sortOrder: 0)
        makeQRCode(name: "刪", sortOrder: 1, deleted: true)
        makeProfile()

        let s = try snapshot(.full)

        XCTAssertEqual(Set(s.events.map(\.id)), [a.event.id, b.event.id])
        XCTAssertEqual(s.events.first { $0.id == a.event.id }?.bundles.count, 2, "含已刪除的套餐")
        XCTAssertEqual(s.events.first { $0.id == a.event.id }?.discounts.count, 2, "含已刪除的折扣")
        XCTAssertEqual(s.events.first { $0.id == a.event.id }?.purgedAt, now)
        XCTAssertEqual(s.categories.count, 2)
        XCTAssertEqual(s.products.count, 2)
        XCTAssertNotNil(s.products.first?.deletedAt)
        XCTAssertEqual(s.transactions.count, 2)
        XCTAssertEqual(s.voids.count, 2)
        XCTAssertEqual(s.inventoryChanges.count, 2)
        XCTAssertEqual(s.qrCodes.map(\.name), ["活", "刪"])
        XCTAssertNotNil(s.qrCodes.last?.deletedAt)
        XCTAssertEqual(s.profile?.name, "我")
        XCTAssertEqual(s.bundleImages.count, 4, "兩個場次各兩張（含已刪除套餐）")
        XCTAssertEqual(s.bundleImages[a.bundleId], Data([1, 2, 3]))
    }

    func testEventSnapshotContainsOnlyThatEventAndItsLedger() throws {
        let a = makeEventWithLedger(title: "A")
        let b = makeEventWithLedger(title: "B", imageBytes: [8])
        makeProfile()

        let s = try snapshot(.event(a.event.id))

        XCTAssertEqual(s.events.map(\.id), [a.event.id])
        XCTAssertEqual(s.categories.map(\.id), [a.category.id])
        XCTAssertEqual(s.products.map(\.id), [a.product.id])
        XCTAssertEqual(s.transactions.map(\.id), [a.transaction.id])
        XCTAssertEqual(s.voids.map(\.id), [a.void.id])
        XCTAssertEqual(s.inventoryChanges.map(\.id), [a.change.id])
        XCTAssertEqual(s.bundleImages.count, 2)
        XCTAssertNil(s.bundleImages[b.bundleId])
        XCTAssertNil(s.profile)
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
        XCTAssertEqual(full.manifest.formatVersion, 1)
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
        XCTAssertEqual(decoded.bundleImages, s.bundleImages)
    }

    /// 走真正的 managedObjectModel：每個 entity 的每個 attribute 都要在對應 record 的 JSON 裡有同名 key。
    /// 之後新增欄位卻沒進備份，這裡會失敗。
    func testEveryCoreDataAttributeIsCoveredByBackup() throws {
        makeEventWithLedger(title: "A")
        makeQRCode(name: "A", sortOrder: 0, deleted: true)
        makeProfile()
        let s = try snapshot(.full)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: BackupCodec.encode(s)) as? [String: Any])

        // entity → (JSON 區塊, CoreData 以 JSON 存放的欄位 → record 上的 key)
        let mapping: [String: (section: String, renamed: [String: String])] = [
            "CDEventEntity": ("events", ["bundlesData": "bundles", "discountsData": "discounts"]),
            "CDCategoryEntity": ("categories", [:]),
            "CDProductEntity": ("products", [:]),
            "CDTransactionEntity": ("transactions", ["itemsData": "items", "appliedDiscountsData": "appliedDiscounts"]),
            "CDTransactionVoidEntity": ("voids", [:]),
            "CDInventoryChangeEntity": ("inventoryChanges", [:]),
            "CDQRCodeEntity": ("qrCodes", [:]),
            "CDUserProfileEntity": ("profile", [:]),
        ]
        // 流水帳 entity 的 updatedAt 等於建立時間（交易 timestamp、作廢 voidedAt、異動 timestamp），
        // 匯入時由那個欄位推得，不另外存
        let derived: Set<String> = [
            "CDTransactionEntity.updatedAt", "CDTransactionVoidEntity.updatedAt", "CDInventoryChangeEntity.updatedAt",
        ]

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
