//
//  AddEventCategoryInputTests.swift
//  TilliTests
//
//  場次設定的新增類別輸入：與折扣同一套規則（+ 常駐、有誤時不能按、儲存時重複的輸入只清掉）。
//

import XCTest
@testable import Tilli

@MainActor
final class AddEventCategoryInputTests: XCTestCase {

    private func makeViewModel() -> AddEventViewModel {
        AddEventViewModel(eventToEdit: nil)
    }

    func testCannotAddEmptyOrDuplicateCategory() {
        let vm = makeViewModel()
        XCTAssertFalse(vm.categoryEditor.canAddCategory, "沒輸入時 + 不能按")

        vm.categoryEditor.newCategory = "甜點"
        XCTAssertTrue(vm.categoryEditor.canAddCategory)
        XCTAssertNil(vm.categoryEditor.tryAddCategory())

        vm.categoryEditor.newCategory = " 甜點 "
        XCTAssertFalse(vm.categoryEditor.canAddCategory, "重複時 + 不能按")
        XCTAssertEqual(vm.categoryEditor.validateCategoryValue(), String.localized("addEventCategoryExists"))

        vm.categoryEditor.newCategory = "飲料"
        XCTAssertTrue(vm.categoryEditor.canAddCategory)
    }

    func testSavingWithDuplicatePendingCategoryClearsItAndSucceeds() {
        let vm = makeViewModel()
        vm.eventName = "市集"
        vm.categoryEditor.newCategory = "甜點"
        XCTAssertNil(vm.categoryEditor.tryAddCategory())

        // 輸入欄留著已存在的名稱就按儲存：該類別本來就有，清掉輸入欄、照常儲存
        vm.categoryEditor.newCategory = "甜點"
        guard case .success = vm.validateSave() else {
            return XCTFail("重複的未送出類別不應擋住儲存")
        }
        XCTAssertEqual(vm.categoryEditor.newCategory, "")
        XCTAssertEqual(vm.categoryEditor.categories.count, 1)
    }
}
