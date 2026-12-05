//
//  AddEventDiscountTests.swift
//  TilliTests
//
//  Created by Peiyun on 2026/9/20.
//
//  場次設定的折扣管理：分兩區、新增時不排序、儲存時才排序。
//

import XCTest
@testable import Tilli

@MainActor
final class AddEventDiscountTests: XCTestCase {

    private func makeViewModel() -> AddEventViewModel {
        AddEventViewModel(eventToEdit: nil)
    }

    @discardableResult
    private func add(_ vm: AddEventViewModel, _ type: DiscountType, _ value: String) -> String? {
        if type == .percentage { vm.discountEditor.newPercentageValue = value } else { vm.discountEditor.newAmountValue = value }
        return vm.discountEditor.tryAddDiscount(type: type)
    }

    // MARK: - 型別由「在哪一區輸入」決定

    func testAddingToEachSectionProducesCorrectType() {
        let vm = makeViewModel()

        XCTAssertNil(add(vm, .percentage, "10"))
        XCTAssertNil(add(vm, .amount, "20"))

        XCTAssertEqual(vm.discountEditor.percentageDiscounts.map(\.value), [10])
        XCTAssertEqual(vm.discountEditor.amountDiscounts.map(\.value), [20])
    }

    func testInputFieldIsClearedAfterAdding() {
        let vm = makeViewModel()

        add(vm, .percentage, "10")

        XCTAssertEqual(vm.discountEditor.newPercentageValue, "")
        XCTAssertEqual(vm.discountEditor.newAmountValue, "", "另一區的輸入不該被動到")
    }

    // MARK: - ⭐ 新增時不排序（避免輸入時位置跳動）

    func testNewDiscountsKeepInsertionOrderWhileEditing() {
        let vm = makeViewModel()

        add(vm, .percentage, "20")
        add(vm, .percentage, "5")
        add(vm, .percentage, "10")

        XCTAssertEqual(vm.discountEditor.percentageDiscounts.map(\.value), [20, 5, 10],
                       "編輯中維持輸入順序，新增的接在最後")
    }

    func testDeletingDoesNotReorder() {
        let vm = makeViewModel()

        add(vm, .amount, "50")
        add(vm, .amount, "10")
        add(vm, .amount, "30")
        vm.discountEditor.deleteDiscount(vm.discountEditor.amountDiscounts[1])   // 刪掉 10

        XCTAssertEqual(vm.discountEditor.amountDiscounts.map(\.value), [50, 30])
    }

    // MARK: - ⭐ 儲存時才升冪

    func testSortedForStoragePutsPercentageFirstThenAscending() {
        let discounts: [DiscountModel] = [
            .amount(50), .percentage(20), .amount(10), .percentage(5)
        ]

        let sorted = discounts.sortedForStorage

        XCTAssertEqual(sorted.map(\.type), [.percentage, .percentage, .amount, .amount])
        XCTAssertEqual(sorted.map(\.value), [5, 20, 10, 50])
    }

    func testSortedForStorageHandlesSingleTypeAndEmpty() {
        XCTAssertTrue([DiscountModel]().sortedForStorage.isEmpty)
        XCTAssertEqual(
            [DiscountModel.percentage(20), .percentage(5)].sortedForStorage.map(\.value),
            [5, 20]
        )
    }

    // MARK: - 驗證（各區獨立查重）

    func testDuplicateIsRejectedWithinSameTypeOnly() {
        let vm = makeViewModel()

        add(vm, .percentage, "10")

        XCTAssertNotNil(add(vm, .percentage, "10"), "同一區重複要被擋下")
        XCTAssertNil(add(vm, .amount, "10"), "不同區的相同數值是合法的")
    }

    func testPercentageOverHundredIsRejected() {
        let vm = makeViewModel()

        XCTAssertNotNil(add(vm, .percentage, "101"))
        XCTAssertNil(add(vm, .amount, "101"), "減額折扣沒有 100 的上限")
    }

    func testNonIntegerAndNonPositiveAreRejected() {
        let vm = makeViewModel()

        XCTAssertNotNil(add(vm, .percentage, "10.5"))
        XCTAssertNotNil(add(vm, .amount, "0"))
        XCTAssertNotNil(add(vm, .amount, "-5"))
        XCTAssertNotNil(add(vm, .amount, "abc"))
        XCTAssertTrue(vm.discountEditor.discounts.isEmpty)
    }

    func testEmptyInputIsRejectedWithMessage() {
        let vm = makeViewModel()
        XCTAssertNotNil(vm.discountEditor.tryAddDiscount(type: .percentage))
    }

    // MARK: - 重複的折扣

    func testCannotAddDuplicateOrInvalidButCanAddNewValue() {
        let vm = makeViewModel()
        add(vm, .percentage, "10")

        vm.discountEditor.newPercentageValue = "10"
        XCTAssertFalse(vm.discountEditor.canAddDiscount(type: .percentage), "重複時 + 不能按")
        XCTAssertEqual(vm.discountEditor.validateDiscountValue(for: .percentage), String.localized("addEventDiscountDuplicate"))

        vm.discountEditor.newPercentageValue = "150"
        XCTAssertFalse(vm.discountEditor.canAddDiscount(type: .percentage))

        vm.discountEditor.newPercentageValue = ""
        XCTAssertFalse(vm.discountEditor.canAddDiscount(type: .percentage), "沒輸入時 + 不能按")

        vm.discountEditor.newPercentageValue = "20"
        XCTAssertTrue(vm.discountEditor.canAddDiscount(type: .percentage))
    }

    func testSavingWithDuplicatePendingDiscountClearsItAndSucceeds() {
        let vm = makeViewModel()
        vm.eventName = "市集"
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertNil(vm.categoryEditor.tryAddCategory())
        add(vm, .percentage, "10")
        add(vm, .amount, "25")

        // 輸入欄留著已存在的值就按儲存：該折扣本來就有，清掉輸入欄、照常儲存
        vm.discountEditor.newPercentageValue = "10"
        vm.discountEditor.newAmountValue = "25"
        guard case .success = vm.validateSave() else {
            return XCTFail("重複的未送出折扣不應擋住儲存")
        }
        XCTAssertEqual(vm.discountEditor.newPercentageValue, "")
        XCTAssertEqual(vm.discountEditor.newAmountValue, "")
        XCTAssertEqual(vm.discountEditor.discounts.count, 2)
    }

    func testSavingWithInvalidPendingDiscountStillFails() {
        let vm = makeViewModel()
        vm.eventName = "市集"
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertNil(vm.categoryEditor.tryAddCategory())
        vm.discountEditor.newPercentageValue = "150"
        guard case .failure = vm.validateSave() else {
            return XCTFail("超過 100% 仍要擋下")
        }
    }

    // MARK: - 軟刪除（寫入時比對已存 JSON）

    func testRemovingDiscountMarksItDeletedInJSON() throws {
        let container = TestStore.makeInMemoryContainer()
        let repository = EventRepository(container: container)
        let event = CDEventEntity(context: container.viewContext)
        event.id = UUID()
        event.title = "場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        let keep = DiscountModel.percentage(10)
        let drop = DiscountModel.amount(20)
        event.discountsData = try JSONEncoder().encode([keep, drop])
        try container.viewContext.save()

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var model = event.toModel()
        model.discounts = [keep]
        XCTAssertTrue(repository.updateEvent(model, categories: repository.fetchCategories(forEventId: model.id), now: now))
        XCTAssertEqual(event.discounts.map(\.id), [keep.id], "刪除的折扣從 JSON 拿掉")
        XCTAssertEqual(event.toModel().discounts.map(\.id), [keep.id])
    }

    // MARK: - 類別（與折扣同一套輸入規則）

    func testCannotAddEmptyOrDuplicateCategory() {
        let vm = makeViewModel()
        XCTAssertFalse(vm.categoryEditor.canAddCategory, "沒輸入時 + 不能按")

        vm.categoryEditor.newCategory = "甜點"
        XCTAssertTrue(vm.categoryEditor.canAddCategory)
        XCTAssertNil(vm.categoryEditor.tryAddCategory())

        vm.categoryEditor.newCategory = " 甜點 "
        XCTAssertFalse(vm.categoryEditor.canAddCategory, "重複時 + 不能按")
        XCTAssertEqual(vm.categoryEditor.validateCategoryValue(), String.localized("addEventCategoryExists"))
    }

    func testSavingWithDuplicatePendingCategoryClearsItAndSucceeds() {
        let vm = makeViewModel()
        vm.eventName = "市集"
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertNil(vm.categoryEditor.tryAddCategory())

        vm.categoryEditor.newCategory = "甜點"
        guard case .success = vm.validateSave() else {
            return XCTFail("重複的未送出類別不應擋住儲存")
        }
        XCTAssertEqual(vm.categoryEditor.newCategory, "")
        XCTAssertEqual(vm.categoryEditor.categories.count, 1)
    }
}
