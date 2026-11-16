//
//  BundleDeletionImpactTests.swift
//  TilliTests
//
//  刪除商品（或類別內所有商品）對套餐／組合的影響：套餐一併刪除；
//  組合拿掉候選，剩下未刪除的候選（含已下架）不足 N 時一併刪除。
//

import XCTest
@testable import Tilli

final class BundleDeletionImpactTests: XCTestCase {

    private let a = UUID()
    private let b = UUID()
    private let c = UUID()

    private func impact(deleting ids: Set<UUID>, bundles: [BundleModel], active: Set<UUID>) -> BundleDeletionImpact {
        BundleDeletionImpact.impact(ofDeleting: ids, bundles: bundles, activeProductIds: active)
    }

    func testFixedBundleContainingProductIsDeleted() {
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a, b])

        let result = impact(deleting: [a], bundles: [teaSet], active: [a, b, c])

        XCTAssertEqual(result.deletedBundles.map(\.id), [teaSet.id])
        XCTAssertTrue(result.trimmedCombos.isEmpty)
        XCTAssertTrue(result.deletedCombos.isEmpty)
        XCTAssertEqual(result.deletedRecordIds, [teaSet.id])
    }

    func testComboKeepsWhenEnoughCandidatesRemain() {
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b, c])

        let result = impact(deleting: [a], bundles: [combo], active: [a, b, c])

        XCTAssertEqual(result.trimmedCombos.map(\.id), [combo.id])
        XCTAssertEqual(result.trimmedCombos.first?.productIds, [b, c])
        XCTAssertTrue(result.deletedCombos.isEmpty)
        XCTAssertTrue(result.deletedBundles.isEmpty)
    }

    func testComboDeletedWhenCandidatesFallBelowN() {
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b])

        let result = impact(deleting: [a], bundles: [combo], active: [a, b])

        XCTAssertEqual(result.deletedCombos.map(\.id), [combo.id])
        XCTAssertTrue(result.trimmedCombos.isEmpty)
    }

    func testDeletedProductsDoNotCountAsCandidates() {
        // C 已刪除（不在 activeProductIds）→ 刪 A 後只剩 B，不足 2
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b, c])

        let result = impact(deleting: [a], bundles: [combo], active: [a, b])

        XCTAssertEqual(result.deletedCombos.map(\.id), [combo.id])
        XCTAssertTrue(result.trimmedCombos.isEmpty)
    }

    func testDisabledProductsStillCountAsCandidates() {
        // 已下架的商品仍在 activeProductIds（未刪除），照樣算候選
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b, c])
        let disabledC = c

        let result = impact(deleting: [a], bundles: [combo], active: [a, b, disabledC])

        XCTAssertEqual(result.trimmedCombos.map(\.id), [combo.id])
    }

    func testUnrelatedBundlesUntouched() {
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [b, c])
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [b, c])

        let result = impact(deleting: [a], bundles: [teaSet, combo], active: [a, b, c])

        XCTAssertTrue(result.isEmpty)
        XCTAssertEqual(result.applied(to: [teaSet, combo]), [teaSet, combo])
    }

    func testAlreadyDeletedBundlesAreIgnored() {
        var teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a, b])
        teaSet.deletedAt = Date()

        XCTAssertTrue(impact(deleting: [a], bundles: [teaSet], active: [a, b]).isEmpty)
    }

    func testAppliedRemovesDeletedAndTrimsCombos() {
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a, b])
        let combo = BundleModel.comboMock(name: "任選 2 件", count: 2, productIds: [a, b, c])
        let other = BundleModel.fixedMock(name: "別的套餐", productIds: [b, c])

        let result = impact(deleting: [a], bundles: [teaSet, combo, other], active: [a, b, c])
        let applied = result.applied(to: [teaSet, combo, other])

        XCTAssertEqual(applied.map(\.id), [combo.id, other.id])
        XCTAssertEqual(applied.first?.productIds, [b, c])
    }

    func testConfirmationMessageNamesEveryAffectedBundle() {
        let teaSet = BundleModel.fixedMock(name: "下午茶套餐", productIds: [a, b])
        let trimmed = BundleModel.comboMock(name: "任選兩件", count: 2, productIds: [a, b, c])
        let tooFew = BundleModel.comboMock(name: "雙拼", count: 2, productIds: [a, b])

        let message = impact(deleting: [a], bundles: [teaSet, trimmed, tooFew], active: [a, b, c])
            .confirmationMessage(for: .product)

        XCTAssertTrue(message.contains("下午茶套餐"), message)
        XCTAssertTrue(message.contains("任選兩件"), message)
        XCTAssertTrue(message.contains("雙拼"), message)
    }
}
