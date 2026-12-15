//
//  EventDateRulesTests.swift
//  TilliTests
//
//  場次日期規則（`EventDateRules`）：場次設定頁、Repository 寫入守衛、收銀的交易日期檢查共用同一份。
//

import XCTest
@testable import Tilli

final class EventDateRulesTests: XCTestCase {

    private let calendar = Calendar.current
    private lazy var d0 = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

    private func day(_ offset: Int, hour: Int = 0) -> Date {
        let date = calendar.date(byAdding: .day, value: offset, to: d0)!
        return calendar.date(byAdding: .hour, value: hour, to: date)!
    }

    private func single(_ offset: Int) -> EventModel {
        .mock(startDate: day(offset), endDate: day(offset), dateType: .single)
    }

    private func multi(_ start: Int, _ end: Int?) -> EventModel {
        .mock(startDate: day(start), endDate: end.map { day($0) }, dateType: .multi)
    }

    private func permanent(_ start: Int, end: Int? = nil) -> EventModel {
        .mock(startDate: day(start), endDate: end.map { day($0) }, dateType: .permanent)
    }

    // MARK: - 場次設定：一般規則

    func testValidDatesWithoutTransactionsPass() {
        XCTAssertNil(EventDateRules.validate(single(0), transactionRange: nil))
        XCTAssertNil(EventDateRules.validate(multi(0, 2), transactionRange: nil))
        XCTAssertNil(EventDateRules.validate(permanent(0), transactionRange: nil))
    }

    func testMultiDayWithoutEndDateIsRejected() {
        XCTAssertEqual(EventDateRules.validate(multi(0, nil), transactionRange: nil), .missingEndDate)
    }

    func testMultiDayEndingOnTheStartDayIsRejected() {
        let sameDay = EventModel.mock(startDate: day(0), endDate: day(0, hour: 20), dateType: .multi)
        XCTAssertEqual(EventDateRules.validate(sameDay, transactionRange: nil), .endNotAfterStart)
    }

    func testMultiDayEndingBeforeStartIsRejected() {
        XCTAssertEqual(EventDateRules.validate(multi(3, 1), transactionRange: nil), .endNotAfterStart)
    }

    func testMultiDayOf31DaysPassesAnd32DaysIsRejected() {
        XCTAssertNil(EventDateRules.validate(multi(0, 30), transactionRange: nil))
        XCTAssertEqual(EventDateRules.validate(multi(0, 31), transactionRange: nil), .tooManyDays)
    }

    func testPermanentWithEndDateIsRejected() {
        XCTAssertEqual(EventDateRules.validate(permanent(0, end: 3), transactionRange: nil), .permanentHasEndDate)
    }

    // MARK: - 場次設定：要包含已有的交易

    func testSingleDayMustBeTheDayOfAllTransactions() {
        let sameDay = day(0, hour: 9)...day(0, hour: 18)
        XCTAssertNil(EventDateRules.validate(single(0), transactionRange: sameDay))

        let range = day(0, hour: 9)...day(1, hour: 10)
        XCTAssertEqual(EventDateRules.validate(single(0), transactionRange: range),
                       .transactionsOutside(earliest: range.lowerBound, latest: range.upperBound))
    }

    func testMultiDayMustCoverAllTransactions() {
        XCTAssertNil(EventDateRules.validate(multi(0, 2), transactionRange: day(0, hour: 9)...day(2, hour: 23)))

        let early = day(-1, hour: 9)...day(1)
        XCTAssertEqual(EventDateRules.validate(multi(0, 2), transactionRange: early),
                       .transactionsOutside(earliest: early.lowerBound, latest: early.upperBound))
        let late = day(1)...day(3, hour: 1)
        XCTAssertEqual(EventDateRules.validate(multi(0, 2), transactionRange: late),
                       .transactionsOutside(earliest: late.lowerBound, latest: late.upperBound))
    }

    func testPermanentMustStartOnOrBeforeTheFirstTransaction() {
        XCTAssertNil(EventDateRules.validate(permanent(0), transactionRange: day(0, hour: 9)...day(40)))

        let range = day(-1, hour: 9)...day(5)
        XCTAssertEqual(EventDateRules.validate(permanent(0), transactionRange: range),
                       .startAfterFirstTransaction(range.lowerBound))
    }

    // MARK: - 場次設定：傳給過別台的場次只能延長

    func testSharedEventMayExtendButNotShortenTheEndDate() {
        let original = multi(0, 2)
        XCTAssertNil(EventDateRules.validate(multi(0, 5), transactionRange: nil, onlyExtending: original))
        XCTAssertEqual(EventDateRules.validate(multi(0, 1), transactionRange: nil, onlyExtending: original),
                       .sharedDatesOnlyExtend)
    }

    func testSharedEventStartDateMayMoveEarlierButNotLater() {
        let original = multi(0, 2)
        XCTAssertNil(EventDateRules.validate(multi(-1, 2), transactionRange: nil, onlyExtending: original))
        XCTAssertEqual(EventDateRules.validate(multi(1, 2), transactionRange: nil, onlyExtending: original),
                       .sharedDatesOnlyExtend)
    }

    func testSharedEventDateTypeMayWidenButNotNarrow() {
        XCTAssertEqual(EventDateRules.validate(single(0), transactionRange: nil, onlyExtending: multi(0, 2)),
                       .sharedDatesOnlyExtend, "多日 → 單日")
        XCTAssertNil(EventDateRules.validate(multi(0, 1), transactionRange: nil, onlyExtending: single(0)), "單日 → 多日")
        XCTAssertEqual(EventDateRules.validate(multi(0, 30), transactionRange: nil, onlyExtending: permanent(0)),
                       .sharedDatesOnlyExtend, "永久 → 多日")
        XCTAssertNil(EventDateRules.validate(permanent(0), transactionRange: nil, onlyExtending: multi(0, 2)), "多日 → 永久")
    }

    func testUnchangedDatesOfASharedEventPass() {
        XCTAssertNil(EventDateRules.validate(multi(0, 2), transactionRange: nil, onlyExtending: multi(0, 2)))
    }

    func testSharedRuleIsCheckedBeforeTheOtherRules() {
        let range = day(1)...day(1)
        XCTAssertEqual(EventDateRules.validate(multi(0, 1), transactionRange: range, onlyExtending: multi(0, 2)),
                       .sharedDatesOnlyExtend)
    }

    // MARK: - 收銀：交易日期要落在場次期間

    func testSingleDayEventAcceptsTransactionsOnlyOnItsDay() {
        XCTAssertNil(EventDateRules.validateTransactionDate(day(0, hour: 23), in: single(0)))
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(1), in: single(0)), .transactionDateOutsideEvent)
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(-1, hour: 23), in: single(0)), .transactionDateOutsideEvent)
    }

    func testMultiDayEventAcceptsTransactionsWithinItsRange() {
        XCTAssertNil(EventDateRules.validateTransactionDate(day(0), in: multi(0, 2)))
        XCTAssertNil(EventDateRules.validateTransactionDate(day(2, hour: 23), in: multi(0, 2)))
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(3), in: multi(0, 2)), .transactionDateOutsideEvent)
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(-1), in: multi(0, 2)), .transactionDateOutsideEvent)
    }

    func testMultiDayEventWithoutEndDateRejectsTransactions() {
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(0), in: multi(0, nil)), .missingEndDate)
    }

    func testPermanentEventAcceptsTransactionsFromItsStartDay() {
        XCTAssertNil(EventDateRules.validateTransactionDate(day(0), in: permanent(0)))
        XCTAssertNil(EventDateRules.validateTransactionDate(day(400), in: permanent(0)))
        XCTAssertEqual(EventDateRules.validateTransactionDate(day(-1, hour: 23), in: permanent(0)),
                       .transactionDateOutsideEvent)
    }

    // MARK: - 預設結束日期（場次設定頁、複製場次切換類型時）

    func testDefaultEndDateForMultiDayIsStartPlusOne() {
        let start = day(0, hour: 15)
        XCTAssertEqual(EventDateRules.defaultEndDate(for: .multi, start: start), day(1, hour: 15))
    }

    func testDefaultEndDateForSingleDayIsStartAndPermanentHasNone() {
        let start = day(0, hour: 15)
        XCTAssertEqual(EventDateRules.defaultEndDate(for: .single, start: start), start)
        XCTAssertNil(EventDateRules.defaultEndDate(for: .permanent, start: start))
    }

    func testMaxEndDateIsThe31stDayKeepingTheTime() {
        let start = day(0, hour: 15)
        XCTAssertEqual(EventDateRules.maxEndDate(start: start), day(30, hour: 15))
        let multiToMax = EventModel.mock(startDate: start, endDate: EventDateRules.maxEndDate(start: start), dateType: .multi)
        XCTAssertNil(EventDateRules.validate(multiToMax, transactionRange: nil))
        let oneMore = EventModel.mock(startDate: start, endDate: day(31, hour: 15), dateType: .multi)
        XCTAssertEqual(EventDateRules.validate(oneMore, transactionRange: nil), .tooManyDays)
    }

    // MARK: - 顯示文字（xcstrings）

    func testMessagesComeFromLocalizableStrings() {
        let event = single(0)
        XCTAssertEqual(EventDateViolation.sharedDatesOnlyExtend.message(for: event),
                       String.localized("addEventSharedDatesOnlyExtend"))
        XCTAssertEqual(EventDateViolation.endNotAfterStart.message(for: event), String.localized("addEventEndBeforeStart"))
        XCTAssertEqual(EventDateViolation.tooManyDays.message(for: event), String.localized("addEventMaxDays"))

        let min = day(0, hour: 9), max = day(2)
        let minText = DateFormatter.standardDate.string(from: min)
        let maxText = DateFormatter.standardDate.string(from: max)
        XCTAssertEqual(EventDateViolation.transactionsOutside(earliest: min, latest: max).message(for: event),
                       String.localized("addEventDateMustCoverTransactions \(minText) \(maxText)"))
        XCTAssertEqual(EventDateViolation.startAfterFirstTransaction(min).message(for: event),
                       String.localized("addEventStartDateTooLate \(minText)"))
    }

    func testTransactionDateMessageDependsOnTheEventType() {
        let s = single(0), m = multi(0, 2), p = permanent(0)
        XCTAssertEqual(EventDateViolation.transactionDateOutsideEvent.message(for: s),
                       String.localized("dateValidationSingleDay \(s.displayDateRange)"))
        XCTAssertEqual(EventDateViolation.transactionDateOutsideEvent.message(for: m),
                       String.localized("dateValidationMultiDay \(m.displayDateRange)"))
        XCTAssertEqual(EventDateViolation.transactionDateOutsideEvent.message(for: p),
                       String.localized("dateValidationPermanent \(p.displayDateRange)"))
        XCTAssertEqual(EventDateViolation.missingEndDate.message(for: m), String.localized("dateValidationMultiError"))
    }
}

/// `EventRepository` 的寫入守衛走同一份規則：不合規則只拒絕，什麼都不寫
final class EventRepositoryDateGuardTests: XCTestCase {

    /// 固定的「現在」：測試不讀系統時間
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    func testAddEventRejectsDatesThatBreakTheRules() throws {
        let container = TestStore.makeInMemoryContainer()
        let repository = EventRepository(container: container)
        let start = Calendar.current.startOfDay(for: fixedNow)

        XCTAssertFalse(repository.addEvent(.mock(startDate: start, endDate: nil, dateType: .multi)))
        XCTAssertFalse(repository.addEvent(.mock(startDate: start, endDate: start, dateType: .permanent)))
        XCTAssertFalse(repository.addEvent(.mock(title: "  ", startDate: start, endDate: start, dateType: .single)))

        let stored = try container.viewContext.count(for: CDEventEntity.fetchRequest())
        XCTAssertEqual(stored, 0)
    }

    func testAddEventRejectsAMultiDayEventOf32Days() throws {
        let container = TestStore.makeInMemoryContainer()
        let repository = EventRepository(container: container)
        let start = Calendar.current.startOfDay(for: fixedNow)
        let day32 = Calendar.current.date(byAdding: .day, value: EventDateRules.maxMultiDayCount, to: start)!

        XCTAssertFalse(repository.addEvent(.mock(startDate: start, endDate: day32, dateType: .multi)))

        XCTAssertEqual(try container.viewContext.count(for: CDEventEntity.fetchRequest()), 0)
    }

    func testUpdateEventRejectsAMultiDayEventOf32DaysAndKeepsTheStoredDates() throws {
        let container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        let start = Calendar.current.startOfDay(for: fixedNow)
        let day3 = Calendar.current.date(byAdding: .day, value: 2, to: start)!
        let original = EventModel.mock(startDate: start, endDate: day3, dateType: .multi)
        let entity = CDEventEntity.make(from: original, in: context)
        entity.ownership = .thisDevice(since: start, deviceName: "測試機")
        try context.save()

        let repository = EventRepository(container: container)
        var tooLong = original
        tooLong.endDate = EventDateRules.maxEndDate(start: start).addingTimeInterval(86400)
        XCTAssertFalse(repository.updateEvent(tooLong, categories: []))

        var atTheLimit = original
        atTheLimit.endDate = EventDateRules.maxEndDate(start: start)
        let stored = try XCTUnwrap(repository.fetchEvent(by: original.id))
        XCTAssertEqual(stored.endDate, day3)
        XCTAssertTrue(repository.updateEvent(atTheLimit, categories: []))
        XCTAssertEqual(repository.fetchEvent(by: original.id)?.endDate, atTheLimit.endDate)
    }
}
