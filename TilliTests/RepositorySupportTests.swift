//
//  RepositorySupportTests.swift
//  TilliTests
//
//  Repository 共用件：`fetchOne` 依 id 取一筆、`saveOrRollback` 存檔失敗時撤回；
//  `TransactionRepository.fetchTransactions(forEventId:dateRange:)` 的範圍是半開區間（與 `TransactionIndex` 一致）。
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

    // MARK: - 日期範圍查詢

    func testDateRangeFetchExcludesEndInstant() throws {
        let event = makeEvent()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let range = DateInterval(start: start, duration: 3600)

        func makeTransaction(timestamp: Date, occurredAt: Date?) -> UUID {
            let transaction = CDTransactionEntity(context: context)
            transaction.id = UUID()
            transaction.eventId = event.id
            transaction.eventTitle = event.title
            transaction.currency = "TWD"
            transaction.totalAmount = NSDecimalNumber(value: 100)
            transaction.paymentMethod = PaymentMethod.cash.rawValue
            transaction.timestamp = timestamp
            transaction.occurredAt = occurredAt
            transaction.items = []
            return transaction.id
        }

        // 記錄時間在範圍內、實際發生時間正好落在 end：displayDate == end，不算在範圍內
        _ = makeTransaction(timestamp: start.addingTimeInterval(60), occurredAt: range.end)
        let atStart = makeTransaction(timestamp: start, occurredAt: nil)
        try context.save()

        let fetched = TransactionRepository(container: container).fetchTransactions(forEventId: event.id, dateRange: range)

        XCTAssertEqual(fetched.map(\.id), [atStart])
    }
}
