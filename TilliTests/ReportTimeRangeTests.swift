//
//  ReportTimeRangeTests.swift
//  TilliTests
//
//  報表時間範圍：左閉右開（結尾是最後一天的下一天 0 點）、超過 60 天的判斷。
//

import XCTest
@testable import Tilli

final class ReportTimeRangeTests: XCTestCase {

    private let calendar = Calendar.current

    private func day(_ offset: Int, from base: Date = Calendar.current.startOfDay(for: Date())) -> Date {
        calendar.date(byAdding: .day, value: offset, to: base)!
    }

    private func multiDayEvent() -> EventModel {
        .mock(startDate: day(-10), endDate: day(-8), dateType: .multi)
    }

    func testRecentRangeOfAnEventThatStartsInTheFutureDoesNotCrash() {
        let event = EventModel.mock(startDate: day(3), endDate: nil, dateType: .permanent)
        let interval = ReportTimeRange(event: event, type: .recent30, now: Date()).dateInterval

        XCTAssertGreaterThanOrEqual(interval.end, interval.start)
    }

    func testEndIsStartOfNextDay() {
        let range = ReportTimeRange(event: multiDayEvent(), type: .all, now: Date())

        XCTAssertEqual(range.dateInterval.start, day(-10))
        XCTAssertEqual(range.dateInterval.end, day(-7))
    }

    func testLastSecondOfLastDayIsInsideAndNextMidnightIsOutside() {
        let range = ReportTimeRange(event: multiDayEvent(), type: .all, now: Date())
        let lastSecond = day(-7).addingTimeInterval(-0.5)

        XCTAssertTrue(range.dateInterval.containsHalfOpen(lastSecond))
        XCTAssertFalse(range.dateInterval.containsHalfOpen(day(-7)))
        XCTAssertTrue(range.dateInterval.containsHalfOpen(day(-10)))
    }

    func testExceedsSixtyDaysOnlyAfterSixty() {
        let event = EventModel.mock(startDate: day(-300), endDate: nil, dateType: .permanent)

        var sixty = ReportTimeRange(event: event, type: .custom, now: Date())
        sixty.customStart = day(-59)
        sixty.customEnd = day(0)
        XCTAssertEqual(sixty.dayCount, 60)
        XCTAssertFalse(sixty.exceedsSixtyDays)

        var sixtyOne = ReportTimeRange(event: event, type: .custom, now: Date())
        sixtyOne.customStart = day(-60)
        sixtyOne.customEnd = day(0)
        XCTAssertEqual(sixtyOne.dayCount, 61)
        XCTAssertTrue(sixtyOne.exceedsSixtyDays)
    }
}
