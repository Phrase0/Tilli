//
//  BundleRepositoryTests.swift
//  TilliTests
//
//  `BundleRepository`：套餐／組合存在 `CDBundleEntity`，依 `eventId` 查詢、軟刪除、排序。
//

import XCTest
import CoreData
@testable import Tilli

final class BundleRepositoryTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var repository: BundleRepository!
    private var context: NSManagedObjectContext { container.viewContext }

    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)
    private let t1 = Date(timeIntervalSince1970: 1_700_086_400)

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        repository = BundleRepository(container: container)
    }

    override func tearDown() {
        repository = nil
        container = nil
        super.tearDown()
    }

    @discardableResult
    private func makeEvent(owner: UUID? = nil) -> UUID {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = t0
        event.createdAt = t0
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        if let owner { event.ownership = Ownership(deviceId: owner, deviceName: "老闆", since: t0) }
        XCTAssertNoThrow(try context.save())
        return event.id
    }

    func testSaveThenFetchKeepsOrderAndImage() {
        let eventId = makeEvent()
        var first = BundleModel.comboMock(name: "任選二", count: 2)
        first.sortOrder = 1
        first.imageData = Data([1, 2, 3])
        first.imageUpdatedAt = t1
        var second = BundleModel.fixedMock(name: "早餐套餐")
        second.sortOrder = 0

        XCTAssertTrue(repository.save([first, second], forEventId: eventId))

        let fetched = repository.fetchBundles(forEventId: eventId)
        XCTAssertEqual(fetched.map(\.id), [second.id, first.id])
        XCTAssertEqual(fetched.last, first)
        XCTAssertEqual(fetched.last?.imageData, Data([1, 2, 3]))

        XCTAssertTrue(repository.updateOrder([first.id, second.id]))
        XCTAssertEqual(repository.fetchBundles(forEventId: eventId).map(\.id), [first.id, second.id])
    }

    func testSaveUpdatesExistingBundleInsteadOfDuplicating() {
        let eventId = makeEvent()
        var bundle = BundleModel.fixedMock(name: "原名")
        XCTAssertTrue(repository.save([bundle], forEventId: eventId))

        bundle.name = "改名"
        bundle.price = 80
        XCTAssertTrue(repository.save([bundle], forEventId: eventId))

        let fetched = repository.fetchBundles(forEventId: eventId)
        XCTAssertEqual(fetched.count, 1)
        XCTAssertEqual(fetched.first?.name, "改名")
        XCTAssertEqual(fetched.first?.price, 80)
    }

    func testSoftDeletedBundleHiddenByDefault() {
        let eventId = makeEvent()
        var kept = BundleModel.fixedMock(name: "留下")
        kept.sortOrder = 0
        var removed = BundleModel.fixedMock(name: "刪掉")
        removed.sortOrder = 1
        removed.imageData = Data([7])
        XCTAssertTrue(repository.save([kept, removed], forEventId: eventId))

        XCTAssertTrue(repository.softDelete(removed.id))

        XCTAssertEqual(repository.fetchBundles(forEventId: eventId).map(\.id), [kept.id])
        let all = repository.fetchBundles(forEventId: eventId, includeDeleted: true)
        XCTAssertEqual(all.map(\.id), [kept.id, removed.id])
        let deleted = all.last
        XCTAssertNotNil(deleted?.deletedAt)
        XCTAssertNil(deleted?.imageData)
        // 已刪除的不能再刪
        XCTAssertFalse(repository.softDelete(removed.id))
    }

    func testFixedBundleKeepsDuplicateProductIds() {
        let eventId = makeEvent()
        let product = UUID()
        let other = UUID()
        let bundle = BundleModel.fixedMock(name: "兩個大福", productIds: [product, product, other])
        XCTAssertTrue(repository.save([bundle], forEventId: eventId))

        let fetched = repository.fetchBundles(forEventId: eventId).first
        XCTAssertEqual(fetched?.productIds, [product, product, other])
        XCTAssertEqual(fetched?.mode, .fixed)
        XCTAssertEqual(fetched?.requiredCount, 3)
    }

    func testFetchIgnoresOtherEvents() {
        let eventA = makeEvent()
        let eventB = makeEvent()
        let bundle = BundleModel.fixedMock(name: "A 的套餐")
        XCTAssertTrue(repository.save([bundle], forEventId: eventA))

        XCTAssertTrue(repository.fetchBundles(forEventId: eventB).isEmpty)
    }

    func testSaveRejectsUnknownEventEvenWithNothingToWrite() {
        XCTAssertFalse(repository.save([BundleModel.fixedMock()], forEventId: UUID()))
        XCTAssertFalse(repository.save([], forEventId: UUID()), "找不到場次一律回傳 false")
        XCTAssertTrue(repository.save([], forEventId: makeEvent()))
    }

    func testSaveOnSoftDeletedBundleDoesNotBringBackItsPhoto() {
        let eventId = makeEvent()
        var bundle = BundleModel.fixedMock(name: "套餐")
        bundle.imageData = Data([1, 2, 3])
        XCTAssertTrue(repository.save([bundle], forEventId: eventId))
        XCTAssertTrue(repository.softDelete(bundle.id))

        // 舊快照（刪除前讀出的、帶著照片）又被存一次
        XCTAssertTrue(repository.save([bundle], forEventId: eventId))

        let stored = repository.fetchBundles(forEventId: eventId, includeDeleted: true).first
        XCTAssertNotNil(stored?.deletedAt, "維持刪除")
        XCTAssertNil(stored?.imageData, "刪除時清掉的照片不會被帶回")
    }

    func testSaveRejectsBundleBelongingToAnotherEvent() {
        let eventA = makeEvent()
        let eventB = makeEvent()
        var bundle = BundleModel.fixedMock(name: "A 的套餐")
        XCTAssertTrue(repository.save([bundle], forEventId: eventA))

        bundle.name = "搬到 B"
        XCTAssertFalse(repository.save([bundle], forEventId: eventB))
        XCTAssertEqual(repository.fetchBundles(forEventId: eventA).first?.name, "A 的套餐")
        XCTAssertTrue(repository.fetchBundles(forEventId: eventB).isEmpty)
    }

    func testNonOwnerCanReorderButNotChangeContentOrDelete() {
        let eventId = makeEvent(owner: UUID())
        var first = BundleModel.fixedMock(name: "第一")
        first.sortOrder = 0
        var second = BundleModel.fixedMock(name: "第二")
        second.sortOrder = 1
        // 不是擁有者的場次：fixture 直接建 entity
        _ = CDBundleEntity.make(from: first, eventId: eventId, in: context)
        _ = CDBundleEntity.make(from: second, eventId: eventId, in: context)
        XCTAssertNoThrow(try context.save())

        var renamed = first
        renamed.name = "改名"
        XCTAssertFalse(repository.save([renamed], forEventId: eventId))
        XCTAssertFalse(repository.save([BundleModel.fixedMock(name: "新的")], forEventId: eventId))
        XCTAssertFalse(repository.softDelete(first.id))

        var reordered = first
        reordered.sortOrder = 5
        XCTAssertFalse(repository.save([reordered], forEventId: eventId), "只送一部分：不是完整的排序，拒絕")
        var secondFirst = second
        secondFirst.sortOrder = 0
        reordered.sortOrder = 1
        XCTAssertTrue(repository.save([secondFirst, reordered], forEventId: eventId), "全部送來、只改排序：放行")
        XCTAssertTrue(repository.updateOrder([second.id, first.id]))

        let fetched = repository.fetchBundles(forEventId: eventId)
        XCTAssertEqual(fetched.map(\.id), [second.id, first.id])
        XCTAssertEqual(fetched.map(\.name), ["第二", "第一"])
    }
}
