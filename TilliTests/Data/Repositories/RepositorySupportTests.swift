//
//  RepositorySupportTests.swift
//  TilliTests
//
//  Repository 共用件：`fetchOne` 依 id 取一筆、`saveOrRollback` 存檔失敗時撤回。
//

import XCTest
import CoreData
@testable import Tilli

final class RepositorySupportTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    private func makeEvent() -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        return event
    }

    // MARK: - saveOrRollback

    func testSaveOrRollbackDiscardsChangesOnFailure() {
        // 類別的 eventId 必填：沒寫就存檔失敗
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "飲料"

        XCTAssertFalse(context.saveOrRollback("test"))
        XCTAssertFalse(context.hasChanges)
    }

    func testSaveOrRollbackReturnsTrueOnSuccess() throws {
        let event = makeEvent()

        XCTAssertTrue(context.saveOrRollback("test"))
        XCTAssertFalse(context.hasChanges)
        XCTAssertFalse(event.objectID.isTemporaryID)
    }

    // MARK: - fetchOne

    func testFetchOneFindsEntityById() throws {
        let event = makeEvent()
        _ = makeEvent()
        try context.save()

        XCTAssertEqual(context.fetchOne(CDEventEntity.self, id: event.id), event)
        XCTAssertNil(context.fetchOne(CDEventEntity.self, id: UUID()))
    }
}
