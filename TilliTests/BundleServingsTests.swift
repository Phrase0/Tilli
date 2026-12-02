//
//  BundleServingsTests.swift
//  TilliTests
//
//  套餐份數、組合組數：同一筆交易同一個套餐／組合的列算出幾份、幾組。
//

import XCTest
@testable import Tilli

final class BundleServingsTests: XCTestCase {

    private let bundleId = UUID()

    private func fixedItem(quantity: Int) -> SummaryItemModel {
        .mock(quantity: quantity, bundleId: bundleId, bundleName: "午茶套餐", bundleKind: .fixed)
    }

    private func comboItem(quantity: Int, groupCount: Int?) -> SummaryItemModel {
        .mock(quantity: quantity, bundleId: bundleId, bundleName: "甜點任選", bundleKind: .chooseAny, bundleGroupCount: groupCount)
    }

    func testFixedServingsFromEqualMembers() {
        XCTAssertEqual(BundleServings.fixedServings(of: [fixedItem(quantity: 2), fixedItem(quantity: 2)]), 2)
    }

    func testFixedServingsTakesTheSmallestMemberQuantity() {
        // 成員重複（如大福 ×2）時該列數量是份數的倍數，取最小者當份數
        XCTAssertEqual(BundleServings.fixedServings(of: [fixedItem(quantity: 4), fixedItem(quantity: 2)]), 2)
    }

    func testFixedServingsOfNoItemsIsZero() {
        XCTAssertEqual(BundleServings.fixedServings(of: []), 0)
    }

    func testComboGroupsAreNotMultipliedByTheNumberOfRows() {
        // 涵蓋列每列都帶同一個組數，兩列也只算 3 組，不是 6
        XCTAssertEqual(BundleServings.comboGroups(of: [comboItem(quantity: 2, groupCount: 3), comboItem(quantity: 1, groupCount: 3)]), 3)
    }

    func testComboGroupsWithoutSnapshotIsNil() {
        XCTAssertNil(BundleServings.comboGroups(of: [comboItem(quantity: 3, groupCount: nil)]))
        XCTAssertNil(BundleServings.comboGroups(of: []))
    }
}
