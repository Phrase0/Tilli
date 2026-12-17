//
//  AdPassRemainingLabelTests.swift
//  TilliTests
//
//  「還可以看」的剩餘時間：不足一秒算一秒，剛看完是 5:00。
//

import XCTest
@testable import Tilli

final class AdPassRemainingLabelTests: XCTestCase {

    @MainActor
    func testRemainingTimeRoundsUpToWholeSeconds() {
        XCTAssertEqual(AdPassRemainingLabel.text(.seconds(300)), "5:00")
        XCTAssertEqual(AdPassRemainingLabel.text(.milliseconds(299_200)), "5:00")
        XCTAssertEqual(AdPassRemainingLabel.text(.seconds(299)), "4:59")
        XCTAssertEqual(AdPassRemainingLabel.text(.milliseconds(59_001)), "1:00")
        XCTAssertEqual(AdPassRemainingLabel.text(.milliseconds(1)), "0:01")
    }
}
