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
    /// 所有測試共用的「現在」（不讀時鐘，跨午夜跑也不會變）
    private let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

    private func day(_ offset: Int, from base: Date? = nil) -> Date {
        calendar.date(byAdding: .day, value: offset, to: base ?? calendar.startOfDay(for: fixedNow))!
    }

    private func multiDayEvent() -> EventModel {
        .mock(startDate: day(-10), endDate: day(-8), dateType: .multi)
    }

    func testRecentRangeOfAnEventThatStartsInTheFutureDoesNotCrash() {
        let event = EventModel.mock(startDate: day(3), endDate: nil, dateType: .permanent)
        let interval = ReportTimeRange(event: event, type: .recent30, now: fixedNow).dateInterval(now: fixedNow)

        XCTAssertGreaterThanOrEqual(interval.end, interval.start)
    }

    func testEndIsStartOfNextDay() {
        let range = ReportTimeRange(event: multiDayEvent(), type: .all, now: fixedNow)

        XCTAssertEqual(range.dateInterval(now: fixedNow).start, day(-10))
        XCTAssertEqual(range.dateInterval(now: fixedNow).end, day(-7))
    }

    func testLastSecondOfLastDayIsInsideAndNextMidnightIsOutside() {
        let range = ReportTimeRange(event: multiDayEvent(), type: .all, now: fixedNow)
        let lastSecond = day(-7).addingTimeInterval(-0.5)

        XCTAssertTrue(range.dateInterval(now: fixedNow).containsHalfOpen(lastSecond))
        XCTAssertFalse(range.dateInterval(now: fixedNow).containsHalfOpen(day(-7)))
        XCTAssertTrue(range.dateInterval(now: fixedNow).containsHalfOpen(day(-10)))
    }

    func testExceedsSixtyDaysOnlyAfterSixty() {
        let event = EventModel.mock(startDate: day(-300), endDate: nil, dateType: .permanent)

        var sixty = ReportTimeRange(event: event, type: .custom, now: fixedNow)
        sixty.customStart = day(-59)
        sixty.customEnd = day(0)
        XCTAssertEqual(sixty.dayCount(now: fixedNow), 60)
        XCTAssertFalse(sixty.exceedsSixtyDays(now: fixedNow))

        var sixtyOne = ReportTimeRange(event: event, type: .custom, now: fixedNow)
        sixtyOne.customStart = day(-60)
        sixtyOne.customEnd = day(0)
        XCTAssertEqual(sixtyOne.dayCount(now: fixedNow), 61)
        XCTAssertTrue(sixtyOne.exceedsSixtyDays(now: fixedNow))
    }

    // MARK: - 以傳入的 now 計算

    private func permanentEvent() -> EventModel {
        .mock(startDate: day(-100, from: calendar.startOfDay(for: fixedNow)), endDate: nil, dateType: .permanent)
    }

    func testTodayUsesInjectedNow() {
        let range = ReportTimeRange(event: permanentEvent(), type: .today, now: fixedNow)
        let today = calendar.startOfDay(for: fixedNow)
        XCTAssertEqual(range.actualStart(now: fixedNow), today)
        XCTAssertEqual(range.actualEnd(now: fixedNow), today)
        XCTAssertEqual(range.dayCount(now: fixedNow), 1)
    }

    func testRecent7UsesInjectedNow() {
        let range = ReportTimeRange(event: permanentEvent(), type: .recent7, now: fixedNow)
        let today = calendar.startOfDay(for: fixedNow)
        XCTAssertEqual(range.actualStart(now: fixedNow), day(-6, from: today))
        XCTAssertEqual(range.actualEnd(now: fixedNow), today)
        XCTAssertEqual(range.dayCount(now: fixedNow), 7)
    }

    func testRecent30UsesInjectedNow() {
        let range = ReportTimeRange(event: permanentEvent(), type: .recent30, now: fixedNow)
        let today = calendar.startOfDay(for: fixedNow)
        XCTAssertEqual(range.actualStart(now: fixedNow), day(-29, from: today))
        XCTAssertEqual(range.actualEnd(now: fixedNow), today)
        XCTAssertEqual(range.dayCount(now: fixedNow), 30)
    }

    func testIntervalMovesWhenNowCrossesMidnight() {
        let range = ReportTimeRange(event: permanentEvent(), type: .today, now: fixedNow)
        let tomorrow = day(1, from: fixedNow)
        XCTAssertEqual(range.dateInterval(now: fixedNow).start, calendar.startOfDay(for: fixedNow))
        XCTAssertNotEqual(range.dateInterval(now: fixedNow), range.dateInterval(now: tomorrow))
        XCTAssertEqual(range.dateInterval(now: tomorrow).start, calendar.startOfDay(for: tomorrow))
    }
}
