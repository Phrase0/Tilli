//
//  InventoryChangeHistoryTests.swift
//  TilliTests
//
//  商品詳細頁的異動紀錄：不分時間範圍、依日分組，同一天同一個原因合成一組（一筆也是一組），點開看單筆。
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

    private func change(_ amount: Int, _ reason: InventoryChangeReason, at time: Date,
                        custom: String? = nil) -> InventoryChangeModel {
        InventoryChangeModel(productId: UUID(), change: amount, reason: reason, customReason: custom, timestamp: time)
    }

    func testSameReasonOfADayMergesIntoOneGroup() throws {
        let changes = [
            change(-1, .salesOut, at: date(7, 10)),
            change(-2, .salesOut, at: date(7, 12)),
            change(-1, .salesOut, at: date(7, 14)),
            change(30, .purchase, at: date(7, 9)),
            change(20, .purchase, at: date(7, 16)),
        ]
        let days = InventoryChangeHistory.days(changes, calendar: calendar)

        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days[0].id, date(7, 0))
        XCTAssertEqual(days[0].groups.map(\.reason), [.purchase, .salesOut], "依各組最後一筆的時間新到舊")
        let sales = days[0].groups[1]
        XCTAssertEqual(sales.total, -4)
        XCTAssertEqual(sales.count, 3)
        XCTAssertEqual(sales.first, date(7, 10))
        XCTAssertEqual(sales.last, date(7, 14))
        XCTAssertEqual(sales.changes.map(\.timestamp), [date(7, 14), date(7, 12), date(7, 10)], "明細新到舊")
        XCTAssertEqual(days[0].groups[0].total, 50)
    }

    func testSingleChangeIsStillAGroup() {
        let days = InventoryChangeHistory.days([change(-2, .damaged, at: date(7, 9))], calendar: calendar)

        XCTAssertEqual(days[0].groups.count, 1)
        XCTAssertEqual(days[0].groups[0].count, 1)
        XCTAssertEqual(days[0].groups[0].first, days[0].groups[0].last)
    }

    func testAdjustmentsWithDifferentCustomReasonsShareAGroup() {
        let changes = [
            change(3, .adjustment, at: date(7, 9), custom: "朋友送的"),
            change(-1, .adjustment, at: date(7, 11), custom: "試吃"),
        ]
        let days = InventoryChangeHistory.days(changes, calendar: calendar)

        XCTAssertEqual(days[0].groups.count, 1)
        XCTAssertEqual(days[0].groups[0].total, 2)
        XCTAssertEqual(days[0].groups[0].changes.map(\.displayReasonName), ["試吃", "朋友送的"])
    }

    func testDaysAndGroupsAreNewestFirst() {
        let changes = [
            change(-1, .salesOut, at: date(6, 11)),
            change(100, .purchase, at: date(6, 9)),
            change(-1, .salesOut, at: date(7, 10)),
            change(-1, .salesOut, at: date(7, 15)),
            change(30, .purchase, at: date(7, 13)),
            change(1, .voidRestock, at: date(7, 18)),
        ]
        let days = InventoryChangeHistory.days(changes, calendar: calendar)

        XCTAssertEqual(days.map(\.id), [date(7, 0), date(6, 0)])
        XCTAssertEqual(days[0].groups.map(\.last), [date(7, 18), date(7, 15), date(7, 13)])
    }

    func testChangesFarApartAreAllListed() {
        let changes = [
            change(5, .purchase, at: date(1, 0)),
            change(5, .purchase, at: date(31, 23, 59)),
        ]
        XCTAssertEqual(InventoryChangeHistory.days(changes, calendar: calendar).count, 2, "不分時間範圍")
    }

    func testGroupIdsAreUniqueAcrossDaysAndReasons() {
        let changes = [
            change(-1, .salesOut, at: date(6, 11)),
            change(-1, .salesOut, at: date(7, 11)),
            change(5, .purchase, at: date(7, 12)),
        ]
        let ids = InventoryChangeHistory.days(changes, calendar: calendar).flatMap(\.groups).map(\.id)
        XCTAssertEqual(Set(ids).count, 3)
    }
}
