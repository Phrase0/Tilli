import XCTest
@testable import Tilli

final class EventStatusTests: XCTestCase {
    private let cal = Calendar.current

    private func day(_ offset: Int, from base: Date) -> Date {
        cal.date(byAdding: .day, value: offset, to: cal.startOfDay(for: base))!
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testSingleDayEventIsUpcomingOngoingCompleted() {
        let today = day(0, from: now)
        let e = { (offset: Int) in EventModel.mock(startDate: self.day(offset, from: today), endDate: self.day(offset, from: today), dateType: .single) }
        XCTAssertEqual(e(1).status(now: now), .upcoming)
        XCTAssertEqual(e(0).status(now: now), .ongoing)
        XCTAssertEqual(e(-1).status(now: now), .completed)
    }

    func testMultiDayEventIsOngoingInsideRange() {
        let event = EventModel.mock(startDate: day(-1, from: now), endDate: day(1, from: now), dateType: .multi)
        XCTAssertEqual(event.status(now: now), .ongoing)
        XCTAssertEqual(event.status(now: day(2, from: now)), .completed)
        XCTAssertEqual(event.status(now: day(-2, from: now)), .upcoming)
    }

    func testPermanentEventNeverCompletes() {
        let event = EventModel.mock(startDate: day(-400, from: now), endDate: nil, dateType: .permanent)
        XCTAssertEqual(event.status(now: now), .ongoing)
        XCTAssertEqual(event.status(now: day(-500, from: now)), .upcoming)
    }

    func testCurrencyValueFallsBackToTWD() {
        XCTAssertEqual(EventModel.mock(currency: "USD").currencyValue, .usd)
        XCTAssertEqual(EventModel.mock(currency: "XXX").currencyValue, .twd)
    }
}
