//
//  BundleModelPersistenceTests.swift
//  TilliTests
//
//  套餐／組合的 JSON 往返與 CoreData 讀寫。
//

import XCTest
import CoreData
@testable import Tilli

final class BundleModelPersistenceTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var repository: EventRepository!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        repository = EventRepository(container: container)
    }

    override func tearDown() {
        repository = nil
        container = nil
        super.tearDown()
    }

    @discardableResult
    private func makeEvent() -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        try? context.save()
        return event
    }

    // MARK: - Codable

    func testFixedAndChooseAnyBundlesRoundTripThroughJSON() throws {
        let bundles = [
            BundleModel.fixedMock(name: "套餐"),
            BundleModel.comboMock(name: "任選", count: 2)
        ]
        let data = try JSONEncoder().encode(bundles)
        let decoded = try JSONDecoder().decode([BundleModel].self, from: data)
        XCTAssertEqual(decoded, bundles)
        XCTAssertEqual(decoded[0].kind, .fixed)
        XCTAssertEqual(decoded[1].kind, .chooseAny)
        XCTAssertEqual(decoded[1].requiredCount, 2)
        XCTAssertEqual(decoded[0].requiredCount, decoded[0].productIds.count)
    }

    func testBundleDecodesWithDefaultsWhenOptionalKeysMissing() throws {
        let id = UUID()
        let pid = UUID()
        let json = """
        {"id":"\(id.uuidString)","name":"套餐","price":100,"mode":{"fixed":{}},"productIds":["\(pid.uuidString)"]}
        """
        let bundle = try JSONDecoder().decode(BundleModel.self, from: Data(json.utf8))
        XCTAssertFalse(bundle.isDisabled)
        XCTAssertEqual(bundle.createdAt, Date(timeIntervalSince1970: 0))
        XCTAssertEqual(bundle.productIds, [pid])
    }

    func testSummaryItemDecodesMissingBundleFieldsAsZeroAndNil() throws {
        let json = """
        {"id":"\(UUID().uuidString)","productId":"\(UUID().uuidString)","name":"A","price":50,
         "categoryId":"\(UUID().uuidString)","category":"C","quantity":2,"timestamp":0,
         "allocatedDiscount":5}
        """
        let item = try JSONDecoder().decode(SummaryItemModel.self, from: Data(json.utf8))
        XCTAssertEqual(item.bundleDiscount, 0)
        XCTAssertNil(item.bundleKind)
        XCTAssertEqual(item.allocatedDiscount, 5)
    }

    // MARK: - Persistence

    func testSaveBundlesPersistsAndEventModelReadsThemBack() {
        let event = makeEvent()
        let bundles = [BundleModel.fixedMock(), BundleModel.comboMock()]
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertTrue(repository.saveBundles(bundles, forEventId: event.id, now: stamp))

        XCTAssertEqual(EventModel(entity: event).bundles, bundles.map { var b = $0; b.updatedAt = stamp; return b })
        XCTAssertNotNil(event.updatedAt)
    }

    func testSaveBundlesReturnsFalseForUnknownEvent() {
        XCTAssertFalse(repository.saveBundles([BundleModel.fixedMock()], forEventId: UUID()))
    }

    func testSaveBundlesReturnsFalseAndKeepsExistingBundlesWhenEncodingFails() {
        let event = makeEvent()
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        var original = BundleModel.fixedMock(name: "原本的套餐")
        original.updatedAt = stamp
        XCTAssertTrue(repository.saveBundles([original], forEventId: event.id, now: stamp))

        // NaN 日期無法編成 JSON → encode 失敗
        var broken = BundleModel.fixedMock(name: "壞掉的套餐")
        broken.createdAt = Date(timeIntervalSinceReferenceDate: .nan)

        XCTAssertFalse(repository.saveBundles([broken], forEventId: event.id))
        XCTAssertEqual(EventModel(entity: event).bundles, [original], "編碼失敗不可清掉既有套餐")
    }

    func testUpdateEventDoesNotOverwriteBundles() {
        let event = makeEvent()
        let stamp = Date(timeIntervalSince1970: 1_800_000_000)
        var original = BundleModel.fixedMock()
        original.updatedAt = stamp
        XCTAssertTrue(repository.saveBundles([original], forEventId: event.id, now: stamp))

        var stale = EventModel(entity: event)
        stale.bundles = []
        stale.title = "改名後"
        repository.updateEvent(stale)

        XCTAssertEqual(event.title, "改名後", "updateEvent 必須真的執行過，否則這個測試沒意義")
        XCTAssertEqual(EventModel(entity: event).bundles, [original])
    }

    // MARK: - 軟刪除（比對已存 JSON）

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testRemovingBundleMarksItDeletedInJSON() {
        let event = makeEvent()
        let b1 = BundleModel.fixedMock(name: "套餐一")
        let b2 = BundleModel.fixedMock(name: "套餐二")
        XCTAssertTrue(repository.saveBundles([b1, b2], forEventId: event.id))

        XCTAssertTrue(repository.saveBundles([b2], forEventId: event.id, now: now))

        let stored = event.storedBundles
        XCTAssertEqual(stored.count, 2)
        let deleted = stored.first { $0.id == b1.id }
        XCTAssertEqual(deleted?.deletedAt, now)
        XCTAssertEqual(deleted?.updatedAt, now)
        XCTAssertEqual(EventModel(entity: event).bundles.map(\.id), [b2.id])
    }

    func testDeletedBundleStaysDeletedOnLaterSaves() {
        let event = makeEvent()
        let b1 = BundleModel.fixedMock(name: "套餐一")
        let b2 = BundleModel.fixedMock(name: "套餐二")
        XCTAssertTrue(repository.saveBundles([b1, b2], forEventId: event.id))
        XCTAssertTrue(repository.saveBundles([b2], forEventId: event.id, now: now))

        XCTAssertTrue(repository.saveBundles([b2], forEventId: event.id, now: now.addingTimeInterval(100)))

        XCTAssertEqual(event.storedBundles.first { $0.id == b1.id }?.deletedAt, now, "刪除時間不被後續存檔覆蓋")
    }

    func testEditingBundleBumpsUpdatedAtOnlyForChanged() {
        let event = makeEvent()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let b1 = BundleModel.fixedMock(name: "套餐一")
        let b2 = BundleModel.fixedMock(name: "套餐二")
        XCTAssertTrue(repository.saveBundles([b1, b2], forEventId: event.id, now: t0))

        var edited = b1
        edited.name = "改名套餐"
        XCTAssertTrue(repository.saveBundles([edited, b2], forEventId: event.id, now: now))

        let bundles = EventModel(entity: event).bundles
        XCTAssertEqual(bundles.first { $0.id == b1.id }?.updatedAt, now)
        XCTAssertEqual(bundles.first { $0.id == b2.id }?.updatedAt, t0)
    }

    func testDecodingOldBundleJSONWithoutNewFields() throws {
        let id = UUID()
        let p1 = UUID(), p2 = UUID()
        let json = """
        [{"id":"\(id.uuidString)","name":"舊套餐","price":100,"mode":{"fixed":{}},"productIds":["\(p1.uuidString)","\(p2.uuidString)"]}]
        """
        let decoded = try JSONDecoder().decode([BundleModel].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.updatedAt, .distantPast)
        XCTAssertNil(decoded.first?.deletedAt)
        XCTAssertNil(decoded.first?.imageUpdatedAt)
    }

    func testDecodingOldDiscountJSONWithoutNewFields() throws {
        let json = """
        [{"id":"\(UUID().uuidString)","type":"percentage","value":10}]
        """
        let decoded = try JSONDecoder().decode([DiscountModel].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.updatedAt, .distantPast)
        XCTAssertNil(decoded.first?.deletedAt)
    }

    func testInventoryChangeBundleFieldsRoundTripThroughEntity() {
        let bundleId = UUID()
        let model = InventoryChangeModel(
            productId: UUID(), change: -1, reason: .salesOut, timestamp: Date(),
            bundleId: bundleId, bundleName: "午餐套餐"
        )
        let entity = CDInventoryChangeEntity(context: context)
        entity.update(from: model, context: context)

        let back = entity.toModel()
        XCTAssertEqual(back.bundleId, bundleId)
        XCTAssertEqual(back.bundleName, "午餐套餐")
    }
}
