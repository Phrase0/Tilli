//
//  CategoryEditor.swift
//  Tilli
//
//  場次設定頁的類別編輯（值型別，由 `AddEventViewModel` 以 `@Published var categoryEditor` 持有）：
//  新增、改名（空白或重複時恢復原名）、停用、復原、移除、排序。哪些類別能改名或刪除由 VM 依交易判斷。
//

import Foundation

struct CategoryEditor {
    /// 場次未刪除的類別（含停用）
    var categories: [CategoryModel]
    /// 新增類別輸入欄
    var newCategory: String = ""
    /// 正在改名的類別
    private(set) var editingCategoryID: UUID?
    /// 開始改名時的原名（空白或重複時恢復）
    private var originalCategoryName: String?

    init(categories: [CategoryModel]) {
        self.categories = categories
    }

    var sortedCategories: [CategoryModel] {
        categories.sorted(by: { $0.sortOrder < $1.sortOrder })
    }

    var activeSortedCategories: [CategoryModel] {
        categories.active
    }

    var disabledSortedCategories: [CategoryModel] {
        categories.disabled
    }

    var selectedCategory: CategoryModel? {
        sortedCategories.first(where: { $0.id == editingCategoryID })
    }

    /// 類別目前的名稱（編輯中的輸入欄讀它）
    func categoryName(id: UUID) -> String {
        categories.first(where: { $0.id == id })?.name ?? ""
    }

    // MARK: - 改名

    /// 編輯過程中允許任何值（包括空值），驗證在 `finishEditingCategory` 時進行
    mutating func updateCategoryName(id: UUID, newName: String) {
        if let index = categories.firstIndex(where: { $0.id == id }) {
            categories[index].name = newName
        }
    }

    /// 開始改名（先結束上一個編輯、記下原名）。回傳上一個編輯的錯誤訊息，nil 表示沒問題
    @discardableResult
    mutating func startEditingCategory(id: UUID) -> String? {
        var errorMessage: String? = nil
        if editingCategoryID != nil {
            errorMessage = finishEditingCategory()
        }
        if let category = categories.first(where: { $0.id == id }) {
            originalCategoryName = category.name
            editingCategoryID = id
        }
        return errorMessage
    }

    /// 結束改名：名稱空白或與其他類別同名時恢復原名並回傳錯誤訊息；nil 表示成功
    mutating func finishEditingCategory() -> String? {
        defer {
            editingCategoryID = nil
            originalCategoryName = nil
        }

        guard let editingId = editingCategoryID,
              let index = categories.firstIndex(where: { $0.id == editingId }) else {
            return nil
        }

        let currentName = categories[index].name.trimmingCharacters(in: .whitespacesAndNewlines)

        if currentName.isEmpty {
            if let original = originalCategoryName {
                categories[index].name = original
            }
            // 類別名稱不可為空，如需刪除請左滑
            return String.localized("addEventCategoryEmpty")
        }

        let isDuplicate = categories.contains {
            $0.name == currentName && $0.id != editingId
        }
        if isDuplicate {
            if let original = originalCategoryName {
                categories[index].name = original
            }
            // 此類別名稱已存在
            return String.localized("addEventCategoryDuplicate")
        }

        return nil
    }

    // MARK: - 停用／復原／移除

    mutating func removeCategory(byId categoryId: UUID) {
        categories.removeAll { $0.id == categoryId }
    }

    mutating func disableCategory(byId categoryId: UUID) {
        if let index = categories.firstIndex(where: { $0.id == categoryId }) {
            categories[index].isDisabled = true
        }
    }

    mutating func restoreCategory(byId categoryId: UUID) {
        if let index = categories.firstIndex(where: { $0.id == categoryId }) {
            categories[index].isDisabled = false
        }
    }

    // MARK: - 排序

    /// 移動啟用中類別的順序；重新編號時跳過停用類別佔用的 sortOrder
    mutating func moveCategory(from source: IndexSet, to destination: Int) {
        var activeCategories = activeSortedCategories
        activeCategories.move(fromOffsets: source, toOffset: destination)

        let disabledSortOrders = Set(categories.filter { $0.isDisabled }.map { $0.sortOrder })

        var newSortOrder = 0
        for category in activeCategories {
            while disabledSortOrders.contains(newSortOrder) {
                newSortOrder += 1
            }
            if let index = categories.firstIndex(where: { $0.id == category.id }) {
                categories[index].sortOrder = newSortOrder
            }
            newSortOrder += 1
        }
    }

    // MARK: - 新增

    /// 新增類別輸入欄的錯誤訊息（空白不顯示錯誤）
    func validateCategoryValue() -> String? {
        let trimmed = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if categories.contains(where: { $0.name == trimmed }) {
            // 此類別已存在
            return String.localized("addEventCategoryExists")
        }
        return nil
    }

    /// 新增類別的 + 能不能按：有輸入且通過驗證（重複時不能按，錯誤直接顯示在輸入欄下方）
    var canAddCategory: Bool {
        !newCategory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && validateCategoryValue() == nil
    }

    /// 把輸入欄的類別加在最後（sortOrder = 目前最大值 + 1）並清空輸入欄；失敗回傳錯誤訊息
    mutating func tryAddCategory() -> String? {
        let trimmed = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let error = validateCategoryValue() {
            return error
        }

        let maxSortOrder = categories.map { $0.sortOrder }.max() ?? -1
        var new = CategoryModel(id: UUID(), name: trimmed)
        new.sortOrder = maxSortOrder + 1
        categories.append(new)
        newCategory = ""
        return nil
    }

    /// 存檔前：結束編輯中的改名、加入輸入欄還沒按 + 的類別。
    /// 輸入欄與既有類別同名時只清掉輸入欄（該類別本來就有，儲存結果相同）。回傳錯誤訊息，nil 表示可以繼續
    mutating func commitPendingInput() -> String? {
        if let error = finishEditingCategory() {
            return error
        }
        if validateCategoryValue() != nil {
            newCategory = ""
            return nil
        }
        return tryAddCategory()
    }
}
