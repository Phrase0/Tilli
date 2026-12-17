//
//  DateFormatterTests.swift
//  TilliTests
//
//  日期文字一律用西元年，手機行事曆設成民國曆、佛曆也一樣。
//

import XCTest
@testable import Tilli

final class DateFormatterTests: XCTestCase {

    private let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!

    func testFixedFormatUsesGregorianYear() {
        for id in ["zh_TW@calendar=roc", "th_TH@calendar=buddhist", "zh_TW"] {
            let formatter = DateFormatter.gregorian(format: "yyyy/MM/dd", locale: Locale(identifier: id))
            XCTAssertEqual(formatter.string(from: date), "2026/12/17", id)
        }
    }

    func testTemplateUsesGregorianYearAndKeepsLanguage() {
        let expected = DateFormatter.gregorian(template: "yyyy MMMM", locale: Locale(identifier: "zh_TW")).string(from: date)
        let roc = DateFormatter.gregorian(template: "yyyy MMMM", locale: Locale(identifier: "zh_TW@calendar=roc")).string(from: date)
        XCTAssertTrue(expected.contains("2026"))
        XCTAssertEqual(roc, expected)
    }
}
