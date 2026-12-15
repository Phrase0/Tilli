//
//  EventDuplicatorTests.swift
//  TilliTests
//
//  複製場次的寫入邊界：名稱空白或日期不合 `EventDateRules` 時拒絕，什麼都不寫。
//

import XCTest
import CoreData
@testable import Tilli

final class EventDuplicatorTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var duplicator: EventDuplicator!
    private var originalId: UUID!
    private let day = Date(timeIntervalSince1970: 1_600_000_000)

    override func setUpWithError() throws {
        try super.setUpWithError()
        container = TestStore.makeInMemoryContainer()
        duplicator = EventDuplicator(container: container)
        let original = EventModel.mock(title: "原場次", startDate: day, endDate: day)
        _ = CDEventEntity.make(from: original, in: container.viewContext)
        try container.viewContext.save()
        originalId = original.id
    }

    override func tearDown() {
        duplicator = nil
        container = nil
        super.tearDown()
    }

    private func storedEventCount() throws -> Int {
        try container.viewContext.count(for: CDEventEntity.fetchRequest())
    }

    private func days(_ n: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: n, to: day)!
    }

    func testValidSingleDayCopyIsWritten() throws {
        let copy = duplicator.duplicate(
            originalEventId: originalId, newTitle: "複本",
            newStartDate: day, newEndDate: day, newDateType: .single
        )

        XCTAssertEqual(copy?.title, "複本")
        XCTAssertEqual(try storedEventCount(), 2)
    }

    func testBlankTitleIsRejectedAndNothingIsWritten() throws {
        let copy = duplicator.duplicate(
            originalEventId: originalId, newTitle: "  \n",
            newStartDate: day, newEndDate: day, newDateType: .single
        )

        XCTAssertNil(copy)
        XCTAssertEqual(try storedEventCount(), 1)
    }

    func testMultiDayEndingOnStartDayIsRejected() throws {
        let copy = duplicator.duplicate(
            originalEventId: originalId, newTitle: "複本",
            newStartDate: day, newEndDate: day, newDateType: .multi
        )

        XCTAssertNil(copy)
        XCTAssertEqual(try storedEventCount(), 1)
    }

    func testMultiDayLongerThanMaxDaysIsRejected() throws {
        let copy = duplicator.duplicate(
            originalEventId: originalId, newTitle: "複本",
            newStartDate: day, newEndDate: days(EventDateRules.maxMultiDayCount), newDateType: .multi
        )

        XCTAssertNil(copy)
        XCTAssertEqual(try storedEventCount(), 1)
    }

    func testPermanentWithEndDateIsRejected() throws {
        let copy = duplicator.duplicate(
            originalEventId: originalId, newTitle: "複本",
            newStartDate: day, newEndDate: days(3), newDateType: .permanent
        )

        XCTAssertNil(copy)
        XCTAssertEqual(try storedEventCount(), 1)
    }
}
