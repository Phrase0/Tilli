//
//  InventoryChangeHistoryTests.swift
//  TilliTests
//
//  商品詳細頁的異動紀錄：依日分組、同一天的銷售出庫合成一列、其他異動逐筆列出。
//

import XCTest
@testable import Tilli

final class InventoryChangeHistoryTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func change(_ amount: Int, _ reason: InventoryChangeReason, at time: Date) -> InventoryChangeModel {
        InventoryChangeModel(productId: UUID(), change: amount, reason: reason, customReason: nil, timestamp: time)
    }

    private var wholeMonth: DateInterval { DateInterval(start: date(1, 0), end: date(31, 0)) }

    func testSalesOfADayMergeIntoOneEntry() throws {
        let changes = [
            change(-1, .salesOut, at: date(7, 10)),
            change(-2, .salesOut, at: date(7, 12)),
            change(-1, .salesOut, at: date(7, 14)),
        ]
        let days = InventoryChangeHistory.days(changes, in: wholeMonth, calendar: calendar)

        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].id, date(7, 0))
        XCTAssertEqual(days[0].entries.count, 1)
        guard case .sales(let summary) = days[0].entries[0] else { return XCTFail("應為銷售合併列") }
        XCTAssertEqual(summary.total, -4)
        XCTAssertEqual(summary.count, 3)
        XCTAssertEqual(summary.first, date(7, 10))
        XCTAssertEqual(summary.last, date(7, 14))
        XCTAssertEqual(summary.changes.map(\.timestamp), [date(7, 14), date(7, 12), date(7, 10)], "明細新到舊")
    }

    func testManualChangesStayIndividual() {
        let changes = [
            change(30, .purchase, at: date(7, 9)),
            change(-2, .inventoryLoss, at: date(7, 18)),
            change(1, .voidRestock, at: date(7, 13)),
        ]
        let days = InventoryChangeHistory.days(changes, in: wholeMonth, calendar: calendar)

        XCTAssertEqual(days[0].entries.count, 3)
        XCTAssertEqual(days[0].entries.map(\.latest), [date(7, 18), date(7, 13), date(7, 9)])
    }

    func testDaysAndEntriesAreNewestFirst() {
        let changes = [
            change(-1, .salesOut, at: date(6, 11)),
            change(100, .purchase, at: date(6, 9)),
            change(-1, .salesOut, at: date(7, 10)),
            change(-1, .salesOut, at: date(7, 15)),
            change(30, .purchase, at: date(7, 13)),
        ]
        let days = InventoryChangeHistory.days(changes, in: wholeMonth, calendar: calendar)

        XCTAssertEqual(days.map(\.id), [date(7, 0), date(6, 0)])
        XCTAssertEqual(days[0].entries.map(\.latest), [date(7, 15), date(7, 13)], "銷售列用當天最後一筆銷售的時間排序")
        guard case .sales = days[0].entries[0] else { return XCTFail("最新的是銷售列") }
    }

    func testChangesOutsideRangeAreDropped() {
        let interval = DateInterval(start: date(7, 0), end: date(8, 0))
        let changes = [
            change(5, .purchase, at: date(6, 23, 59)),
            change(5, .purchase, at: date(7, 0)),
            change(5, .purchase, at: date(8, 0)),
        ]
        let days = InventoryChangeHistory.days(changes, in: interval, calendar: calendar)

        XCTAssertEqual(days.flatMap(\.entries).map(\.latest), [date(7, 0)], "半開區間：含開始、不含結束")
    }

    func testEntryIdsAreUniqueAcrossDays() {
        let changes = [
            change(-1, .salesOut, at: date(6, 11)),
            change(-1, .salesOut, at: date(7, 11)),
        ]
        let ids = InventoryChangeHistory.days(changes, in: wholeMonth, calendar: calendar).flatMap(\.entries).map(\.id)
        XCTAssertEqual(Set(ids).count, 2)
    }
}
