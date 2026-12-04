//
//  BundleModelPersistenceTests.swift
//  TilliTests
//
//  套餐／組合的 JSON 往返（備份檔用）與更新場次不動套餐。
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

    func testUpdateEventDoesNotTouchBundles() throws {
        let event = makeEvent()
        let original = BundleModel.fixedMock()
        XCTAssertTrue(BundleRepository(container: container).save([original], forEventId: event.id))

        var edited = event.toModel()
        edited.title = "改名後"
        _ = repository.updateEvent(edited, categories: repository.fetchCategories(forEventId: edited.id))

        XCTAssertEqual(event.title, "改名後", "updateEvent 必須真的執行過，否則這個測試沒意義")
        XCTAssertEqual(try event.storedBundles(), [original])
    }

    func testDecodingOldBundleJSONWithoutNewFields() throws {
        let id = UUID()
        let p1 = UUID(), p2 = UUID()
        let json = """
        [{"id":"\(id.uuidString)","name":"舊套餐","price":100,"mode":{"fixed":{}},"productIds":["\(p1.uuidString)","\(p2.uuidString)"]}]
        """
        let decoded = try JSONDecoder().decode([BundleModel].self, from: Data(json.utf8))
        XCTAssertNil(decoded.first?.imageUpdatedAt)
    }

    func testDecodingOldDiscountJSONWithoutNewFields() throws {
        let json = """
        [{"id":"\(UUID().uuidString)","type":"percentage","value":10}]
        """
        let decoded = try JSONDecoder().decode([DiscountModel].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.first?.value, 10)
    }

    func testInventoryChangeBundleFieldsRoundTripThroughEntity() {
        let model = InventoryChangeModel(
            productId: UUID(), change: -1, reason: .salesOut, timestamp: Date(),
            bundleName: "午餐套餐"
        )
        let entity = CDInventoryChangeEntity.make(from: model, in: context)

        let back = entity.toModel()
        XCTAssertEqual(back.bundleName, "午餐套餐")
    }
}
