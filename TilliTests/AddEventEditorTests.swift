//
//  AddEventEditorTests.swift
//  TilliTests
//
//  場次設定頁的兩個值型別：類別編輯（`CategoryEditor`）與折扣輸入（`DiscountEditor`）。
//

import XCTest
@testable import Tilli

final class CategoryEditorTests: XCTestCase {

    private func editor(_ names: [String]) -> CategoryEditor {
        CategoryEditor(categories: names.enumerated().map { CategoryModel.mock(name: $1, sortOrder: $0) })
    }

    func testCategoryEditorRenameKeepsSortOrder() throws {
        var editor = editor(["飲料", "點心", "周邊"])
        let snack = try XCTUnwrap(editor.categories.first { $0.name == "點心" })

        editor.startEditingCategory(id: snack.id)
        editor.updateCategoryName(id: snack.id, newName: "甜點")
        XCTAssertNil(editor.finishEditingCategory())

        XCTAssertEqual(editor.sortedCategories.map(\.name), ["飲料", "甜點", "周邊"])
        XCTAssertEqual(editor.categories.first { $0.id == snack.id }?.sortOrder, 1)
        XCTAssertNil(editor.editingCategoryID)
    }

    func testCategoryEditorEmptyOrDuplicateRenameRestoresOriginalName() throws {
        var editor = editor(["飲料", "點心"])
        let snack = try XCTUnwrap(editor.categories.first { $0.name == "點心" })

        editor.startEditingCategory(id: snack.id)
        editor.updateCategoryName(id: snack.id, newName: "  ")
        XCTAssertEqual(editor.finishEditingCategory(), String.localized("addEventCategoryEmpty"))
        XCTAssertEqual(editor.categoryName(id: snack.id), "點心")

        editor.startEditingCategory(id: snack.id)
        editor.updateCategoryName(id: snack.id, newName: "飲料")
        XCTAssertEqual(editor.finishEditingCategory(), String.localized("addEventCategoryDuplicate"))
        XCTAssertEqual(editor.categoryName(id: snack.id), "點心")
    }

    func testCategoryEditorAddAppendsAfterHighestSortOrder() {
        var editor = editor(["飲料", "點心"])
        editor.newCategory = "  周邊 "
        XCTAssertTrue(editor.canAddCategory)
        XCTAssertNil(editor.tryAddCategory())

        XCTAssertEqual(editor.sortedCategories.map(\.name), ["飲料", "點心", "周邊"])
        XCTAssertEqual(editor.sortedCategories.last?.sortOrder, 2)
        XCTAssertEqual(editor.newCategory, "")

        editor.newCategory = "飲料"
        XCTAssertFalse(editor.canAddCategory)
        XCTAssertEqual(editor.tryAddCategory(), String.localized("addEventCategoryExists"))
    }

    func testCategoryEditorMoveSkipsSortOrdersOfDisabledCategories() throws {
        var editor = editor(["A", "B", "C"])
        let b = try XCTUnwrap(editor.categories.first { $0.name == "B" })
        editor.disableCategory(byId: b.id)

        // 啟用中：A(0)、C(2)；把 C 移到最前
        editor.moveCategory(from: IndexSet(integer: 1), to: 0)

        XCTAssertEqual(editor.activeSortedCategories.map(\.name), ["C", "A"])
        XCTAssertEqual(editor.categories.first { $0.name == "C" }?.sortOrder, 0)
        XCTAssertEqual(editor.categories.first { $0.name == "A" }?.sortOrder, 2, "跳過停用類別佔用的 1")
        XCTAssertEqual(editor.disabledSortedCategories.map(\.name), ["B"])
    }

    func testCategoryEditorCommitPendingInputAddsTypedCategoryAndIgnoresExistingName() {
        var editor = editor(["飲料"])
        editor.newCategory = "飲料"
        XCTAssertNil(editor.commitPendingInput())
        XCTAssertEqual(editor.categories.count, 1, "與既有類別同名只清掉輸入欄")
        XCTAssertEqual(editor.newCategory, "")

        editor.newCategory = "點心"
        XCTAssertNil(editor.commitPendingInput())
        XCTAssertEqual(editor.sortedCategories.map(\.name), ["飲料", "點心"])
    }
}

final class DiscountEditorTests: XCTestCase {

    func testDiscountEditorAddsToTheTypedSectionInInputOrder() {
        var editor = DiscountEditor(discounts: [])
        editor.newPercentageValue = "20"
        XCTAssertNil(editor.tryAddDiscount(type: .percentage))
        editor.newPercentageValue = "10"
        XCTAssertNil(editor.tryAddDiscount(type: .percentage))
        editor.newAmountValue = "50"
        XCTAssertNil(editor.tryAddDiscount(type: .amount))

        XCTAssertEqual(editor.percentageDiscounts.map(\.value), [20, 10], "新增時不排序")
        XCTAssertEqual(editor.amountDiscounts.map(\.value), [50])
        XCTAssertEqual(editor.newPercentageValue, "")
        XCTAssertEqual(editor.newAmountValue, "")
    }

    func testDiscountEditorRejectsInvalidValues() {
        var editor = DiscountEditor(discounts: [.percentage(10)])
        editor.newPercentageValue = "150"
        XCTAssertEqual(editor.validateDiscountValue(for: .percentage), String.localized("addEventDiscountMax"))
        editor.newPercentageValue = "10"
        XCTAssertEqual(editor.validateDiscountValue(for: .percentage), String.localized("addEventDiscountDuplicate"))
        XCTAssertFalse(editor.canAddDiscount(type: .percentage))
        editor.newAmountValue = "1.5"
        XCTAssertEqual(editor.validateDiscountValue(for: .amount), String.localized("addEventDiscountInteger"))
        editor.newAmountValue = "abc"
        XCTAssertEqual(editor.tryAddDiscount(type: .amount), String.localized("addEventInvalidValue"))
        editor.newAmountValue = ""
        XCTAssertEqual(editor.tryAddDiscount(type: .amount), String.localized("addEventEnterValue"))
    }

    func testDiscountEditorCommitPendingInputsSkipsDuplicatesAndAddsNewValues() {
        var editor = DiscountEditor(discounts: [.percentage(10)])
        editor.newPercentageValue = "10"
        editor.newAmountValue = "30"
        XCTAssertNil(editor.commitPendingInputs())

        XCTAssertEqual(editor.percentageDiscounts.map(\.value), [10], "重複的只清掉輸入欄")
        XCTAssertEqual(editor.amountDiscounts.map(\.value), [30])
        XCTAssertEqual(editor.newPercentageValue, "")

        editor.newAmountValue = "0"
        XCTAssertEqual(editor.commitPendingInputs(), String.localized("addEventInvalidValue"))
    }

    func testDiscountEditorDeleteRemovesOnlyThatDiscount() {
        let keep = DiscountModel.percentage(10)
        let drop = DiscountModel.amount(5)
        var editor = DiscountEditor(discounts: [keep, drop])
        editor.deleteDiscount(drop)
        XCTAssertEqual(editor.discounts.map(\.id), [keep.id])
    }
}
