//
//  SharePercentageTests.swift
//  TilliTests
//
//  占比：最大餘數法讓合計恆為 100；有值但算出 0 顯示「<1%」。
//

import XCTest
@testable import Tilli

final class SharePercentageTests: XCTestCase {

    func testThreeEqualValuesSplitAs34_33_33() {
        XCTAssertEqual(SharePercentage.split([1, 1, 1]), [34, 33, 33])
    }

    func testAlwaysSumsToHundred() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<50 {
            let count = Int.random(in: 1...9, using: &generator)
            let values = (0..<count).map { _ in Decimal(Int.random(in: 0...5000, using: &generator)) }
            guard values.contains(where: { $0 > 0 }) else { continue }
            XCTAssertEqual(SharePercentage.split(values).reduce(0, +), 100, "values: \(values)")
        }
    }

    func testZeroTotalReturnsZeros() {
        XCTAssertEqual(SharePercentage.split([0, 0, 0]), [0, 0, 0])
        XCTAssertEqual(SharePercentage.split([]), [])
    }

    func testSingleValueIs100() {
        XCTAssertEqual(SharePercentage.split([250]), [100])
    }

    func testTinyValueShowsLessThanOnePercent() {
        let percents = SharePercentage.split([1, 10_000])
        XCTAssertEqual(percents, [0, 100])
        XCTAssertEqual(SharePercentage.text(percent: 0, value: 1), "<1%")
        XCTAssertEqual(SharePercentage.text(percent: 0, value: 0), "0%")
        XCTAssertEqual(SharePercentage.text(percent: 32, value: 5), "32%")
    }

    func testLargestRemainderTieKeepsListOrder() {
        // 50 / 50 / 0 都剛好，不需要補點；1 / 1 補點時前面的先拿
        XCTAssertEqual(SharePercentage.split([1, 1]), [50, 50])
        XCTAssertEqual(SharePercentage.split([1, 1, 1, 1, 1, 1, 1]), [15, 15, 14, 14, 14, 14, 14])
    }
}
