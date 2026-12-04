//
//  AddEventViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/6/17.
//

import Foundation
import SwiftUI

class AddEventViewModel: ObservableObject {
    @Published var eventName: String
    @Published var eventDate: Date
    @Published var selectedCurrency: String
    @Published var newCategory: String = ""
    @Published var categories: [CategoryModel]
    @Published var editingCategoryID: UUID?

    // 編輯類別名稱時儲存原始名稱（用於空名稱時恢復）
    var originalCategoryName: String?

    // 多日場次支援
    @Published var dateType: EventDateType
    @Published var endDate: Date

    // 折扣相關狀態
    @Published var discounts: [DiscountModel] = []
    // 折扣輸入：兩區各自一個欄位，型別由「在哪一區輸入」決定，不需要選
    @Published var newPercentageValue: String = ""
    @Published var newAmountValue: String = ""

    // Alert 相關狀態
    @Published var showAlert = false
    @Published var alertMessage = ""
    /// 刪除確認視窗的標題；nil 用預設的「確認刪除」
    @Published var alertTitle: String?
    @Published var categoryPendingDeletion: UUID?
    @Published var categoryPendingRestore: UUID?
    @Published var isDisableAction = false

    // 類別編輯警告（點擊不可編輯類別時顯示）
    @Published var showCategoryEditWarning = false

    var editingEvent: EventModel?

    // 用於獲取最新狀態的 DataManager
    private var transactionDataManager: TransactionRepository?
    private var productRepository: ProductRepository?
    private var bundleRepository: BundleRepository?

    /// 交易索引（建立一次，之後都是 Set.contains）
    private var transactionIndex: TransactionIndex = .empty

    /// 底下還有賣過的商品（含已下架）的類別：只能停用、不能刪。表單開啟時算一次
    private var categoriesWithSoldProducts: Set<UUID> = []

    // 判斷是否有交易記錄（用於決定是否可編輯幣別）
    var isEditingWithTransaction: Bool {
        return hasTransaction()
    }

    // 取得場次的交易筆數
    var transactionCount: Int {
        transactionIndex.transactionCount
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

    // 計算多日場次的天數
    var dayCount: Int? {
        guard dateType == .multi else { return nil }
        let calendar = Calendar.current
        let startDay = calendar.startOfDay(for: eventDate)
        let endDay = calendar.startOfDay(for: endDate)
        let days = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
        return days + 1
    }

    /// 當前幣別
    var currentCurrency: Currency {
        return Currency(rawValue: selectedCurrency) ?? .twd
    }

    /// 場次名稱字數上限
    var eventNameMaxLength: Int {
        return TextHelper.eventNameLimit
    }

    /// 場次名稱剩餘字數
    var eventNameRemainingCharacters: Int {
        return TextHelper.remainingCharacters(for: eventName, limit: TextHelper.eventNameLimit)
    }

    /// 截斷場次名稱至上限
    func enforceEventNameLimit() {
        eventName = TextHelper.truncateToLimit(eventName, limit: TextHelper.eventNameLimit)
    }

    // MARK: - 日期範圍計算（用於 DatePicker 限制）

    /// 結束日期的可選範圍（多日場次：開始日期隔天 ~ +30天，確保至少 2 天）
    var endDateRange: ClosedRange<Date> {
        let calendar = Calendar.current
        let startDateDay = calendar.startOfDay(for: eventDate)

        // 結束日期：從開始日期隔天開始，最多往後 30 天（總共 31 天）
        let minEndDate = calendar.date(byAdding: .day, value: 1, to: startDateDay)!
        let maxEndDate = calendar.date(byAdding: .day, value: 30, to: startDateDay)!

        return minEndDate...maxEndDate
    }

    /// `categories`：編輯既有場次時，場次目前未刪除的類別（依 sortOrder）
    init(eventToEdit: EventModel? = nil, categories: [CategoryModel] = []) {
        self.editingEvent = eventToEdit
        self.eventName = eventToEdit?.title ?? ""
        self.eventDate = eventToEdit?.startDate ?? Date()
        self.selectedCurrency = eventToEdit?.currency ?? "TWD"
        self.categories = categories
        self.discounts = eventToEdit?.discounts ?? []

        // 初始化場次類型和結束日期
        self.dateType = eventToEdit?.dateType ?? .single

        // 設定結束日期：若是編輯模式使用現有值，否則預設為開始日期 +1 天
        if let existingEndDate = eventToEdit?.endDate {
            self.endDate = existingEndDate
        } else {
            let startDate = eventToEdit?.startDate ?? Date()
            self.endDate = Calendar.current.date(byAdding: .day, value: 1, to: startDate) ?? startDate
        }
    }
    
    /// 更新 DataManager 引用
    func updateDataManagers(transactionDataManager: TransactionRepository, productRepository: ProductRepository,
                            bundleRepository: BundleRepository) {
        self.transactionDataManager = transactionDataManager
        self.productRepository = productRepository
        self.bundleRepository = bundleRepository
        self.transactionIndex = editingEvent.map {
            TransactionIndex(transactions: transactionDataManager.fetchTransactions(forEventId: $0.id))
        } ?? .empty
        let products = editingEvent.map { productRepository.fetchProducts(forEventId: $0.id) } ?? []
        let index = transactionIndex
        self.categoriesWithSoldProducts = Set(
            Dictionary(grouping: products, by: \.categoryId)
                .filter { index.hasTransaction(anyOf: $0.value.map(\.id)) }
                .keys
        )
    }

    func updateCategoryName(id: UUID, newName: String) {
        // 編輯過程中允許任何值（包括空值），驗證在 finishEditingCategory 時進行
        if let index = categories.firstIndex(where: { $0.id == id }) {
            categories[index].name = newName
        }
    }

    /// 開始編輯類別名稱（儲存原名稱）
    /// 返回錯誤訊息（如果舊編輯有問題），nil 表示成功
    @discardableResult
    func startEditingCategory(id: UUID) -> String? {
        // 先結束當前編輯（如果有的話）
        var errorMessage: String? = nil
        if editingCategoryID != nil {
            errorMessage = finishEditingCategory()
        }

        // 開始新的編輯
        if let category = categories.first(where: { $0.id == id }) {
            originalCategoryName = category.name
            editingCategoryID = id
        }

        return errorMessage
    }

    /// 結束編輯類別名稱（檢查是否為空，為空則恢復原名稱）
    /// 返回錯誤訊息，nil 表示成功
    func finishEditingCategory() -> String? {
        // 用 defer 確保清理
        defer {
            editingCategoryID = nil
            originalCategoryName = nil
        }

        guard let editingId = editingCategoryID,
              let index = categories.firstIndex(where: { $0.id == editingId }) else {
            return nil
        }

        let currentName = categories[index].name.trimmingCharacters(in: .whitespacesAndNewlines)

        // 檢查是否為空
        if currentName.isEmpty {
            // 恢復原名稱
            if let original = originalCategoryName {
                categories[index].name = original
            }
            // 類別名稱不可為空，如需刪除請左滑
            return String.localized("addEventCategoryEmpty")
        }

        // 檢查是否與其他類別同名
        let isDuplicate = categories.contains {
            $0.name == currentName && $0.id != editingId
        }
        if isDuplicate {
            // 恢復原名稱
            if let original = originalCategoryName {
                categories[index].name = original
            }
            // 此類別名稱已存在
            return String.localized("addEventCategoryDuplicate")
        }

        return nil
    }

    func removeCategory(byId categoryId: UUID) {
        categories.removeAll { $0.id == categoryId }
    }
    
    func disableCategory(byId categoryId: UUID) {
        if let index = categories.firstIndex(where: { $0.id == categoryId }) {
            categories[index].isDisabled = true
        }
    }
    
    func restoreCategory(byId categoryId: UUID) {
        if let index = categories.firstIndex(where: { $0.id == categoryId }) {
            categories[index].isDisabled = false
        }
    }

    // MARK: - 折扣相關方法

    /// 取得某一區的輸入值
    func newValue(for type: DiscountType) -> String {
        type == .percentage ? newPercentageValue : newAmountValue
    }

    private func clearNewValue(for type: DiscountType) {
        if type == .percentage { newPercentageValue = "" } else { newAmountValue = "" }
    }

    /// 驗證折扣數值
    func validateDiscountValue(for type: DiscountType) -> String? {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)

        guard !trimmed.isEmpty else {
            return nil  // 空值不顯示錯誤
        }

        guard let value = Decimal(string: trimmed), value > 0 else {
            // 請輸入有效的數值
            return String.localized("addEventInvalidValue")
        }

        // 驗證必須是整數（使用 NSDecimalNumber）
        let nsValue = NSDecimalNumber(decimal: value)
        let rounded = nsValue.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain,
            scale: 0,
            raiseOnExactness: false,
            raiseOnOverflow: false,
            raiseOnUnderflow: false,
            raiseOnDivideByZero: false
        ))
        if nsValue.compare(rounded) != .orderedSame {
            // 折扣必須是整數
            return String.localized("addEventDiscountInteger")
        }

        // 百分比不可超過 100
        if type == .percentage && value > 100 {
            // 折扣百分比不可超過 100
            return String.localized("addEventDiscountMax")
        }

        // 檢查是否重複（同一區內）
        let isDuplicate = discounts.contains { $0.type == type && $0.value == value }
        if isDuplicate {
            // 此折扣已存在
            return String.localized("addEventDiscountDuplicate")
        }

        return nil
    }

    /// 輸入欄的 + 能不能按：有輸入且通過驗證（重複、非整數、超過 100% 時不能按，錯誤直接顯示在輸入欄下方）
    func canAddDiscount(type: DiscountType) -> Bool {
        !newValue(for: type).trimmingCharacters(in: .whitespaces).isEmpty && validateDiscountValue(for: type) == nil
    }

    /// 輸入欄的值是否與同一區既有的折扣相同
    private func isDuplicatePending(type: DiscountType) -> Bool {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)
        guard let value = Decimal(string: trimmed) else { return false }
        return discounts.contains { $0.type == type && $0.value == value }
    }

    /// 嘗試新增折扣
    ///
    /// ⭐ **新增時不排序**，一律 append 在最後。
    /// 邊打邊排會讓剛輸入的那一列在清單裡跳來跳去；升冪排序延到儲存時做
    /// （`sortedForStorage`）。POS 的 chip 是即時計算排序，不受這裡影響。
    func tryAddDiscount(type: DiscountType) -> String? {
        let trimmed = newValue(for: type).trimmingCharacters(in: .whitespaces)

        // 空值檢查
        guard !trimmed.isEmpty else {
            // 請輸入數值
            return String.localized("addEventEnterValue")
        }

        // 完整驗證（包含重複檢查）
        if let error = validateDiscountValue(for: type) {
            return error
        }

        guard let value = Decimal(string: trimmed) else {
            // 請輸入有效的數值
            return String.localized("addEventInvalidValue")
        }

        discounts.append(DiscountModel(type: type, value: value))
        clearNewValue(for: type)
        return nil
    }

    /// 刪除折扣
    /// 百分比折扣（**維持輸入順序**，不即時排序 —— 見 `tryAddDiscount`）
    var percentageDiscounts: [DiscountModel] {
        discounts.filter { $0.type == .percentage }
    }

    /// 減額折扣（同上）
    var amountDiscounts: [DiscountModel] {
        discounts.filter { $0.type == .amount }
    }

    func deleteDiscount(_ discount: DiscountModel) {
        discounts.removeAll { $0.id == discount.id }
    }

    /// 移動折扣順序

    // MARK: - 類別相關方法

    /// 移動類別順序（只針對啟用的類別）
    func moveCategory(from source: IndexSet, to destination: Int) {
        // 取得目前啟用類別的排序列表
        var activeCategories = activeSortedCategories

        // 移動位置
        activeCategories.move(fromOffsets: source, toOffset: destination)

        // 收集停用類別的 sortOrder
        let disabledSortOrders = Set(categories.filter { $0.isDisabled }.map { $0.sortOrder })

        // 為啟用類別分配新的 sortOrder，跳過停用類別佔用的值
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

    /// 驗證類別名稱
    func validateCategoryValue() -> String? {
        let trimmed = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else {
            return nil  // 空值不顯示錯誤
        }

        // 檢查是否重複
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

    // 嘗試將 newCategory 加入,成功則清空 newCategory,失敗回傳錯誤訊息
    func tryAddCategory() -> String? {
        let trimmed = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !trimmed.isEmpty else { return nil }

        // 使用 validateCategoryValue() 進行驗證
        if let error = validateCategoryValue() {
            return error
        }

        // 設置 sortOrder 為當前最大值 + 1
        let maxSortOrder = categories.map { $0.sortOrder }.max() ?? -1
        var new = CategoryModel(id: UUID(), name: trimmed)
        new.sortOrder = maxSortOrder + 1
        categories.append(new)
        newCategory = ""

        return nil
    }
    
    /// 檢查類別是否有交易記錄（唯一答案來源是 `TransactionIndex`），決定類別名稱能不能改。
    /// 一律用 `SummaryItem.categoryId` 快照；不傳類別時問整個場次（決定幣別能不能改）。
    func hasTransaction(for categoryId: UUID? = nil) -> Bool {
        guard let categoryId else { return transactionIndex.hasAnyTransaction }
        return transactionIndex.hasTransaction(categoryId: categoryId)
    }
    
    /// 檢查類別是否有產品（從最新數據源）
    func hasProducts(for categoryId: UUID) -> Bool {
        guard let eventId = editingEvent?.id,
              let productRepo = productRepository else {
            return false
        }
        let products = productRepo.fetchProducts(forEventId: eventId)
        return products.contains { $0.categoryId == categoryId }
    }

    /// 判斷類別是否可以編輯名稱（有交易記錄則不可編輯）
    func canEditCategoryName(for categoryId: UUID) -> Bool {
        return !hasTransaction(for: categoryId)
    }

    
    // MARK: - Alert 處理邏輯
    
    /// 處理停用操作（任何類別都能停用）
    func handleDisableAction(for categoryId: UUID) {
        alertTitle = nil
        categoryPendingDeletion = categoryId
        isDisableAction = true
        showAlert = true
    }
    
    /// 刪除類別對套餐／組合的影響（與 `EventRepository` 移除類別時同一份規則）。
    /// 商品與套餐都從 Repository 讀最新的（別頁刪商品時可能已連帶改過套餐），不用表單帶進來的場次快照。
    /// 這張表單裡已移除、尚未儲存的類別先套用，避免同一個套餐／組合重複列出、候選數算錯。
    func deletionImpact(forCategoryId categoryId: UUID) -> BundleDeletionImpact {
        guard let event = editingEvent, let productRepo = productRepository, let bundleRepository else { return .none }
        let products = productRepo.fetchProducts(forEventId: event.id)
        let bundles = bundleRepository.fetchBundles(forEventId: event.id)
        let keptCategoryIds = Set(categories.map(\.id))
        let removedEarlier = Set(products.filter { !keptCategoryIds.contains($0.categoryId) }.map(\.id))
        let allIds = Set(products.map(\.id))

        let earlier = BundleDeletionImpact.impact(
            ofDeleting: removedEarlier, bundles: bundles, activeProductIds: allIds
        )
        return BundleDeletionImpact.impact(
            ofDeleting: Set(products.filter { $0.categoryId == categoryId }.map(\.id)),
            bundles: earlier.applied(to: bundles),
            activeProductIds: allIds.subtracting(removedEarlier)
        )
    }

    /// 處理刪除操作
    func handleDeleteAction(for category: CategoryModel) {
        let impact = deletionImpact(forCategoryId: category.id)
        if !impact.isEmpty {
            // 刪除類別「%@」和裡面的商品？
            alertTitle = String.localized("categoryDeleteImpactTitle \(category.name)")
            alertMessage = impact.confirmationMessage(for: .category)
            categoryPendingDeletion = category.id
            isDisableAction = false
            showAlert = true
        } else if hasProducts(for: category.id) {
            // 有商品 → 警告後再刪除
            alertTitle = nil
            // 此類別仍有產品，確定要刪除嗎？
            alertMessage = String.localized("addEventCategoryHasProducts")
            categoryPendingDeletion = category.id
            isDisableAction = false
            showAlert = true
        } else {
            // 沒有商品 → 直接刪除
            removeCategory(byId: category.id)
        }
    }
    
    /// 處理復原操作
    func handleRestoreAction(for categoryId: UUID) {
        categoryPendingRestore = categoryId
        showAlert = true
    }
    
    /// 確認刪除/停用操作
    func confirmDeletionAction() {
        guard let categoryId = categoryPendingDeletion else { return }
        
        if isDisableAction {
            disableCategory(byId: categoryId)
        } else {
            removeCategory(byId: categoryId)
        }
        
        resetDeletionState()
    }
    
    /// 確認復原操作
    func confirmRestoreAction() {
        guard let categoryId = categoryPendingRestore else { return }
        restoreCategory(byId: categoryId)
        categoryPendingRestore = nil
    }
    
    /// 取消刪除/停用操作
    func cancelDeletionAction() {
        resetDeletionState()
    }
    
    /// 取消復原操作
    func cancelRestoreAction() {
        categoryPendingRestore = nil
    }
    
    /// 重置刪除狀態
    private func resetDeletionState() {
        categoryPendingDeletion = nil
        isDisableAction = false
        alertTitle = nil
    }
    
    /// 類別能不能刪：底下還在的商品（含已下架）都沒賣過才能刪；已刪除商品的交易不擋。
    /// 與 `EventRepository` 移除類別的守衛同一份判斷（`TransactionIndex.hasTransaction(anyOf:)`）。
    func canDeleteCategory(_ categoryId: UUID) -> Bool {
        !categoriesWithSoldProducts.contains(categoryId)
    }
    
    /// 驗證保存條件
    func validateSave() -> ValidationResult {
        // 儲存前先結束編輯中的類別（如果有的話）
        if let error = finishEditingCategory() {
            return .failure(error)
        }

        // 儲存前嘗試新增 newCategory；與既有類別同名時只清掉輸入欄（該類別本來就有，儲存結果相同）
        if validateCategoryValue() != nil {
            newCategory = ""
        } else if let error = tryAddCategory() {
            return .failure(error)
        }

        // 儲存前嘗試新增未按 + 的折扣（兩區各自檢查）。
        // 與既有折扣相同時只清掉輸入欄：那個折扣本來就有，儲存結果相同
        for type in [DiscountType.percentage, .amount]
        where !newValue(for: type).trimmingCharacters(in: .whitespaces).isEmpty {
            if isDuplicatePending(type: type) {
                clearNewValue(for: type)
                continue
            }
            if let error = tryAddDiscount(type: type) {
                return .failure(error)
            }
        }

        if categories.filter({ !$0.isDisabled }).isEmpty {
            // 請至少輸入一個類別
            return .failure(String.localized("addEventNeedCategory"))
        }

        // 驗證日期邏輯
        let dateValidation = validateDates()
        if !dateValidation.isValid {
            // 日期設定有誤
            return .failure(dateValidation.errorMessage ?? String.localized("addEventDateError"))
        }

        return .success
    }

    /// 這個場次匯出或匯入過（`SharedEventRegistry` 有紀錄，不論是否已結束）：日期只能延長、不能縮短
    var datesOnlyExtend: Bool {
        guard let original = editingEvent else { return false }
        return SharedEventRegistry.lastSharedAt(original.id, defaults: sharedDefaults) != nil
    }

    /// 傳給過別台的場次把日期縮短時的訊息；沒有縮短回傳 nil。
    /// 縮短 = 開始日期往後、結束日期往前，或改成範圍更小的類型（永久 → 多日 → 單日）。
    private func sharedDatesViolation() -> String? {
        guard datesOnlyExtend, let original = editingEvent else { return nil }
        let calendar = Calendar.current
        func rank(_ type: EventDateType) -> Int {
            switch type {
            case .single: return 0
            case .multi: return 1
            case .permanent: return 2
            }
        }
        let message = String.localized("addEventSharedDatesOnlyExtend")

        let oldStart = calendar.startOfDay(for: original.startDate)
        let newStart = calendar.startOfDay(for: eventDate)
        if newStart > oldStart { return message }
        if rank(dateType) < rank(original.dateType) { return message }

        // 結束日：單日 = 開始日；多日 = 結束日期；永久沒有結束日（不會縮短）
        func lastDay(type: EventDateType, start: Date, end: Date?) -> Date? {
            switch type {
            case .single: return start
            case .multi: return end.map { calendar.startOfDay(for: $0) }
            case .permanent: return nil
            }
        }
        let oldEnd = lastDay(type: original.dateType, start: oldStart, end: original.endDate)
        let newEnd = lastDay(type: dateType, start: newStart, end: endDate)
        if let oldEnd, let newEnd, newEnd < oldEnd { return message }
        return nil
    }

    /// 驗證日期設定
    func validateDates() -> (isValid: Bool, errorMessage: String?) {
        if let message = sharedDatesViolation() { return (false, message) }
        let calendar = Calendar.current

        switch dateType {
        case .single:
            // 單日場次：檢查是否包含所有交易日期
            if let eventId = editingEvent?.id {
                let transactionDateRange = getTransactionDateRange(for: eventId)
                if let (minDate, maxDate) = transactionDateRange {
                    let eventDay = calendar.startOfDay(for: eventDate)
                    let minDay = calendar.startOfDay(for: minDate)
                    let maxDay = calendar.startOfDay(for: maxDate)

                    // 單日場次：所有交易必須在同一天
                    if minDay != eventDay || maxDay != eventDay {
                        let minDateStr = DateFormatter.standardDate.string(from: minDate)
                        let maxDateStr = DateFormatter.standardDate.string(from: maxDate)
                        // 場次日期必須包含所有交易日期（日期 - 日期）
                        return (false, String.localized("addEventDateMustCoverTransactions \(minDateStr) \(maxDateStr)"))
                    }
                }
            }
            return (true, nil)

        case .multi:
            // 多日場次：結束日期必須晚於開始日期
            let startDay = calendar.startOfDay(for: eventDate)
            let endDay = calendar.startOfDay(for: endDate)

            guard endDay > startDay else {
                // 結束日期必須晚於開始日期
                return (false, String.localized("addEventEndBeforeStart"))
            }

            // 檢查至少需要 2 天
            let daysDifference = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
            guard daysDifference >= 1 else {
                // 多日場次至少需要 2 天
                return (false, String.localized("addEventMinDays"))
            }

            // 檢查最多 31 天
            let totalDays = daysDifference + 1  // 包含起始和結束日
            guard totalDays <= 31 else {
                // 多日場次最多 31 天
                return (false, String.localized("addEventMaxDays"))
            }

            // 檢查是否包含所有交易日期
            if let eventId = editingEvent?.id {
                let transactionDateRange = getTransactionDateRange(for: eventId)
                if let (minDate, maxDate) = transactionDateRange {
                    let minDay = calendar.startOfDay(for: minDate)
                    let maxDay = calendar.startOfDay(for: maxDate)

                    if startDay > minDay || endDay < maxDay {
                        let minDateStr = DateFormatter.standardDate.string(from: minDate)
                        let maxDateStr = DateFormatter.standardDate.string(from: maxDate)
                        // 場次日期必須包含所有交易日期（日期 - 日期）
                        return (false, String.localized("addEventDateMustCoverTransactions \(minDateStr) \(maxDateStr)"))
                    }
                }
            }

            return (true, nil)

        case .permanent:
            // 無限期場次：檢查開始日期是否早於最早的交易
            if let eventId = editingEvent?.id {
                let transactionDateRange = getTransactionDateRange(for: eventId)
                if let (minDate, _) = transactionDateRange {
                    let startDay = calendar.startOfDay(for: eventDate)
                    let minDay = calendar.startOfDay(for: minDate)

                    if startDay > minDay {
                        let minDateStr = DateFormatter.standardDate.string(from: minDate)
                        // 場次開始日期必須早於或等於最早的交易日期（日期）
                        return (false, String.localized("addEventStartDateTooLate \(minDateStr)"))
                    }
                }
            }
            return (true, nil)
        }
    }

    /// 取得場次的交易日期範圍（最早和最晚的交易日期）
    /// 使用 displayDate（優先 occurredAt，否則 timestamp）
    private func getTransactionDateRange(for eventId: UUID) -> (min: Date, max: Date)? {
        guard let transactionManager = transactionDataManager else { return nil }

        let transactions = transactionManager.fetchTransactions(forEventId: eventId)

        guard !transactions.isEmpty else { return nil }

        let dates = transactions.map { $0.displayDate }
        guard let minDate = dates.min(), let maxDate = dates.max() else { return nil }

        return (minDate, maxDate)
    }

    // MARK: - 共用中場次的改價提醒（匯出或匯入過、還沒結束的場次改了收款金額相關設定時，提醒重新傳給對方）

    /// `save()` 之後：場次共用中，且這次新增、修改或刪除了折扣。表單關閉後由場次列表負責顯示提醒。
    @Published var showsRepriceReminder = false
    /// 「共用中」紀錄所在的 UserDefaults 與「今天」，測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    /// 編輯既有場次且折扣（類型＋數值）與原本不同，並且場次共用中（結束日期以存檔後的為準）。
    func repriceReminderNeeded(saved: EventModel) -> Bool {
        guard let original = editingEvent else { return false }
        func signature(_ list: [DiscountModel]) -> Set<String> {
            Set(list.map { "\($0.type)-\($0.value)" })
        }
        guard signature(original.discounts) != signature(saved.discounts) else { return false }
        return SharedEventRegistry.isShared(saved, today: today(), defaults: sharedDefaults)
    }

    func save() -> EventModel {
        let saved = buildEventForSave()
        showsRepriceReminder = repriceReminderNeeded(saved: saved)
        return saved
    }

    private func buildEventForSave() -> EventModel {
        let baseEvent = editingEvent ?? EventModel(
            title: "",
            startDate: Date(),
            endDate: Date(),
            dateType: .single,
            createdAt: Date()
        )

        // 根據場次類型設定 endDate
        let finalEndDate: Date?
        switch dateType {
        case .single:
            finalEndDate = eventDate  // 單日場次：endDate = startDate
        case .multi:
            finalEndDate = endDate      // 多日場次：使用選擇的 endDate
        case .permanent:
            finalEndDate = nil          // 無限期場次：endDate = nil
        }

        return EventModel(
            id: baseEvent.id,
            title: eventName,
            startDate: eventDate,
            endDate: finalEndDate,
            dateType: dateType,
            createdAt: baseEvent.createdAt,
            currency: selectedCurrency,
            // ⭐ 排序在這裡做，不在新增時做（見 tryAddDiscount）
            discounts: discounts.sortedForStorage
        )
    }

    // MARK: - Alert

    func createAlert() -> Alert {
        if categoryPendingRestore != nil {
            // 復原操作的警告
            // 確認復原 / 確定要復原此類別嗎？ / 確認 / 取消
            return Alert(
                title: Text("addEventConfirmRestoreTitle"),
                message: Text("addEventConfirmRestoreMessage"),
                primaryButton: .default(Text("commonConfirm")) { [weak self] in
                    self?.confirmRestoreAction()
                },
                secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                    self?.cancelRestoreAction()
                }
            )
        } else if categoryPendingDeletion != nil {
            if isDisableAction {
                // 確認停用 / 確認 / 取消
                return Alert(
                    title: Text("addEventConfirmDisableTitle"),
                    message: nil,
                    primaryButton: .default(Text("commonConfirm")) { [weak self] in
                        self?.confirmDeletionAction()
                    },
                    secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                        self?.cancelDeletionAction()
                    }
                )
            } else {
                // 刪除操作的警告
                // 確認刪除 / 刪除 / 取消
                return Alert(
                    title: alertTitle.map { Text($0) } ?? Text("addEventConfirmDeleteTitle"),
                    message: Text(alertMessage),
                    primaryButton: .destructive(Text("commonDelete")) { [weak self] in
                        self?.confirmDeletionAction()
                    },
                    secondaryButton: .cancel(Text("commonCancel")) { [weak self] in
                        self?.cancelDeletionAction()
                    }
                )
            }
        } else {
            // 提醒 / 好
            return Alert(
                title: Text("commonReminder"),
                message: Text(alertMessage),
                dismissButton: .default(Text("commonOK"))
            )
        }
    }
}

// MARK: - Helper Enums

enum ValidationResult {
    case success
    case failure(String)
}
