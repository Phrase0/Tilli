import XCTest
import CoreData
@testable import Tilli

/// 每個 entity 的 `make(from:in:)` → `toModel()` 保留所有可編輯欄位；
/// `update(from:)` 不寫 id、建立時間、刪除狀態與擁有者。
final class EntityMappingRoundTripTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_700_086_400)
    private let t2 = Date(timeIntervalSince1970: 1_700_172_800)

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    // MARK: - Round trip

    func testEventRoundTripKeepsAllEditableFields() {
        let original = EventModel(
            id: UUID(), title: "花博市集", startDate: t0, endDate: t1, dateType: .multi,
            createdAt: t2, currency: "USD",
            discounts: [DiscountModel(type: .percentage, value: 10), DiscountModel(type: .amount, value: 30)]
        )
        let entity = CDEventEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testCategoryRoundTripKeepsAllEditableFields() {
        let original = CategoryModel(id: UUID(), name: "飲料", isDisabled: true,
                                     sortOrder: 4, eventId: UUID())
        let entity = CDCategoryEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testProductRoundTripKeepsAllEditableFields() {
        let original = ProductModel(id: UUID(), eventId: UUID(), name: "大福", price: 45.5, stock: -3,
                                    categoryId: UUID(), imageData: Data([1, 2, 3]), isDisabled: true,
                                    createdAt: t1, sortOrder: 7)
        let entity = CDProductEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testBundleRoundTripKeepsAllEditableFields() {
        let product = UUID()
        let combo = BundleModel(id: UUID(), name: "雙拼", price: 150, mode: .chooseAny(count: 2),
                                productIds: [UUID(), UUID(), UUID()], isDisabled: true, createdAt: t1,
                                sortOrder: 3, imageUpdatedAt: t2, imageData: Data([4, 5]))
        let fixed = BundleModel(id: UUID(), name: "兩個大福", price: 80, mode: .fixed,
                                productIds: [product, product], createdAt: t0, sortOrder: 1)
        let eventId = UUID()
        for original in [combo, fixed] {
            let entity = CDBundleEntity.make(from: original, eventId: eventId, in: context)
            XCTAssertEqual(entity.toModel(), original)
            XCTAssertEqual(entity.eventId, eventId)
        }
    }

    func testBundleUpdateLeavesIdCreatedAtDeletionAndEventAlone() {
        let eventId = UUID()
        let bundle = BundleModel(name: "套餐", price: 100, mode: .fixed, productIds: [UUID()],
                                 createdAt: t0, imageData: Data([1]))
        let entity = CDBundleEntity.make(from: bundle, eventId: eventId, in: context)
        entity.deletedAt = t1
        entity.deletedWithEvent = true

        var edited = bundle
        edited.id = UUID()
        edited.name = "改名"
        edited.mode = .chooseAny(count: 1)
        edited.createdAt = t2
        edited.deletedAt = nil
        edited.imageData = nil
        entity.update(from: edited)

        XCTAssertEqual(entity.id, bundle.id)
        XCTAssertEqual(entity.eventId, eventId)
        XCTAssertEqual(entity.name, "改名")
        XCTAssertEqual(entity.kind, "chooseAny")
        XCTAssertEqual(entity.requiredCount, 1)
        XCTAssertEqual(entity.imageData, Data([1]), "已刪除的套餐不寫照片（不被舊快照清掉或帶回）")
        XCTAssertEqual(entity.createdAt, t0)
        XCTAssertEqual(entity.deletedAt, t1)
        XCTAssertTrue(entity.deletedWithEvent)
    }

    func testTransactionRoundTripKeepsAllEditableFields() {
        let item = SummaryItemModel(productId: UUID(), name: "大福", price: 45, categoryId: UUID(),
                                    category: "甜點", quantity: 2, timestamp: t0, allocatedDiscount: 5,
                                    bundleId: UUID(), bundleName: "雙拼", bundleDiscount: 3,
                                    bundleKind: .chooseAny, bundleGroupCount: 1)
        let original = TransactionModel(
            id: UUID(), eventId: UUID(), eventTitle: "花博市集", currency: "TWD", items: [item],
            totalAmount: 85, paymentMethod: .ePayment, timestamp: t1, occurredAt: t0,
            appliedDiscounts: [AppliedDiscount(discountId: UUID(), type: .amount, value: 5, amount: 5)],
            deviceName: "攤位 iPad", paymentQRCodeId: UUID(), paymentQRCodeName: "街口"
        )
        let entity = CDTransactionEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testTransactionVoidRoundTripKeepsAllEditableFields() {
        let original = TransactionVoidModel(id: UUID(), transactionId: UUID(), eventId: UUID(), voidedAt: t1,
                                            reason: .returned, note: "客人說太甜", restocked: true,
                                            deviceName: "攤位 iPad")
        let entity = CDTransactionVoidEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testInventoryChangeRoundTripKeepsAllEditableFields() {
        let original = InventoryChangeModel(id: UUID(), productId: UUID(), change: -4, reason: .inventoryLoss,
                                            transactionId: UUID(), timestamp: t1,
                                            eventId: UUID(), bundleName: "雙拼", deviceName: "攤位 iPad",
                                            voidId: UUID())
        let entity = CDInventoryChangeEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testUnknownStoredReasonFallsBackByDirection() {
        let entity = CDInventoryChangeEntity.make(
            from: InventoryChangeModel(productId: UUID(), change: 3, reason: .purchase, timestamp: t1, eventId: UUID()),
            in: context)
        entity.reason = "somethingNew"
        XCTAssertEqual(entity.toModel().reason, .purchase, "不認得的原因：增加庫存當進貨入庫")
        entity.change = -3
        XCTAssertEqual(entity.toModel().reason, .inventoryLoss, "減少庫存當盤損調整")
    }

    func testQRCodeRoundTripKeepsAllEditableFields() {
        let original = QRCodeModel(id: UUID(), name: "街口", imageData: Data([9, 8]), sortOrder: 2, createdAt: t1)
        let entity = CDQRCodeEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    func testUserProfileRoundTripKeepsAllEditableFields() {
        let original = UserProfileModel(id: UUID(), name: "小攤", imageData: Data([5]))
        let entity = CDUserProfileEntity.make(from: original, in: context)
        XCTAssertEqual(entity.toModel(), original)
    }

    // MARK: - update(from:) 只寫可編輯欄位

    func testEventUpdateLeavesIdCreatedAtDeletionAndOwnerAlone() {
        let event = EventModel(title: "原本", startDate: t0, dateType: .single, createdAt: t0)
        let entity = CDEventEntity.make(from: event, in: context)
        let owner = Ownership(deviceId: UUID(), deviceName: "老闆", since: t0)
        entity.ownership = owner
        entity.deletedAt = t1

        var edited = event
        edited.id = UUID()
        edited.title = "改名"
        edited.createdAt = t2
        edited.ownership = Ownership(deviceId: UUID(), deviceName: "別人", since: t1)
        entity.update(from: edited)

        XCTAssertEqual(entity.id, event.id)
        XCTAssertEqual(entity.title, "改名")
        XCTAssertEqual(entity.createdAt, t0)
        XCTAssertEqual(entity.ownership, owner)
        XCTAssertEqual(entity.deletedAt, t1)
    }

    func testProductUpdateLeavesDeletionAloneAndClearsImageWhenModelHasNone() {
        let product = ProductModel(eventId: UUID(), name: "大福", price: 45, stock: 3, categoryId: UUID(),
                                   imageData: Data([1]), isDisabled: false, createdAt: t0)
        let entity = CDProductEntity.make(from: product, in: context)
        entity.deletedAt = t1
        entity.deletedWithEvent = true

        var edited = product
        edited.imageData = nil
        edited.createdAt = t2
        entity.update(from: edited)

        XCTAssertNil(entity.imageData)
        XCTAssertEqual(entity.createdAt, t0)
        XCTAssertEqual(entity.deletedAt, t1)
        XCTAssertTrue(entity.deletedWithEvent)
    }

    func testQRCodeUpdateLeavesDeletionAndOwnerAlone() {
        let code = QRCodeModel(name: "街口", imageData: Data([1]), createdAt: t0)
        let entity = CDQRCodeEntity.make(from: code, in: context)
        let owner = Ownership(deviceId: UUID(), deviceName: "老闆", since: t0)
        entity.ownership = owner

        var edited = code
        edited.name = "LINE Pay"
        edited.deletedAt = t1
        edited.ownership = Ownership(deviceId: UUID(), deviceName: "別人", since: t1)
        entity.update(from: edited)

        XCTAssertEqual(entity.name, "LINE Pay")
        XCTAssertNil(entity.deletedAt)
        XCTAssertEqual(entity.ownership, owner)
    }

    func testToModelReadsOwnershipAndDeletedAt() {
        let entity = CDQRCodeEntity.make(from: QRCodeModel(name: "碼", createdAt: t0), in: context)
        let owner = Ownership(deviceId: UUID(), deviceName: "老闆", since: t0)
        entity.ownership = owner
        entity.deletedAt = t1
        XCTAssertEqual(entity.toModel().ownership, owner)
        XCTAssertEqual(entity.toModel().deletedAt, t1)
    }
}
