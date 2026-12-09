//
//  AddEventViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/6/17.
//

import Foundation
import Combine

/// 場次設定頁的提醒視窗；`AddEventView` 依它產生 `Alert`
enum AddEventAlertKind: Identifiable {
    /// 確認復原停用的類別
    case confirmRestore(categoryId: UUID)
    /// 確認停用類別
    case confirmDisable(categoryId: UUID)
    /// 確認刪除類別；`title` 為 nil 時用預設的「確認刪除」
    case confirmDelete(categoryId: UUID, title: String?, message: String)
    /// 一般提醒（驗證失敗等）
    case reminder(String)

    var id: String {
        switch self {
        case .confirmRestore(let id): return "restore-\(id)"
        case .confirmDisable(let id): return "disable-\(id)"
        case .confirmDelete(let id, _, _): return "delete-\(id)"
        case .reminder(let message): return "reminder-\(message)"
        }
    }

    /// 確認視窗針對的類別；一般提醒為 nil
    var categoryId: UUID? {
        switch self {
        case .confirmRestore(let id), .confirmDisable(let id), .confirmDelete(let id, _, _): return id
        case .reminder: return nil
        }
    }

    /// 刪除確認的自訂標題
    var title: String? {
        if case .confirmDelete(_, let title, _) = self { return title }
        return nil
    }

    /// 刪除確認或一般提醒的內文
    var message: String? {
        switch self {
        case .confirmDelete(_, _, let message), .reminder(let message): return message
        case .confirmRestore, .confirmDisable: return nil
        }
    }
}

class AddEventViewModel: ObservableObject {
    @Published var eventName: String
    /// 開始日期。多日場次改到結束日當天或之後時，結束日改成預設值（`EventDateRules.defaultEndDate`）
    @Published var eventDate: Date {
        didSet {
            if dateType == .multi, endDate <= eventDate {
                endDate = EventDateRules.defaultEndDate(for: .multi, start: eventDate) ?? eventDate
            }
        }
    }
    @Published var selectedCurrency: String

    /// 類別的新增、改名、停用、排序
    @Published var categoryEditor: CategoryEditor
    /// 折扣兩區的輸入與清單
    @Published var discountEditor: DiscountEditor

    // 多日場次支援
    /// 場次類型。切到多日時結束日改成預設值（開始日隔天）
    @Published var dateType: EventDateType {
        didSet {
            if dateType == .multi, oldValue != .multi {
                endDate = EventDateRules.defaultEndDate(for: .multi, start: eventDate) ?? eventDate
            }
        }
    }
    @Published var endDate: Date

    /// 目前顯示的提醒視窗；關閉時 View 設回 nil
    @Published var alert: AddEventAlertKind?

    // 類別編輯警告（點擊不可編輯類別時顯示）
    @Published var showCategoryEditWarning = false

    var editingEvent: EventModel?
    /// 打開表單時的類別；存檔時不在 `categoryEditor.categories` 的就是這次刪掉的（停用的還在清單裡）
    private let originalCategoryIds: Set<UUID>

    // 用於獲取最新狀態的 DataManager
    private var transactionDataManager: TransactionRepository?
    private var productRepository: ProductRepository?
    private var bundleRepository: BundleRepository?

    /// 交易索引（建立一次，之後都是 Set.contains）
    @Published private(set) var transactionIndex: TransactionIndex = .empty

    /// 底下還有賣過的商品（含已下架）的類別：只能停用、不能刪。表單開啟時算一次
    @Published private(set) var categoriesWithSoldProducts: Set<UUID> = []

    // 判斷是否有交易記錄（用於決定是否可編輯幣別）
    var isEditingWithTransaction: Bool {
        return hasTransaction()
    }

    // 取得場次的交易筆數
    var transactionCount: Int {
        transactionIndex.transactionCount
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

    /// 結束日期的可選範圍（多日場次：開始日期隔天 ~ `EventDateRules.maxEndDate`，至少 2 天）
    var endDateRange: ClosedRange<Date> {
        let startDateDay = Calendar.current.startOfDay(for: eventDate)
        let minEndDate = EventDateRules.defaultEndDate(for: .multi, start: startDateDay) ?? startDateDay
        return minEndDate...EventDateRules.maxEndDate(start: startDateDay)
    }

    /// `categories`：編輯既有場次時，場次目前未刪除的類別（依 sortOrder）
    init(eventToEdit: EventModel? = nil, categories: [CategoryModel] = []) {
        self.editingEvent = eventToEdit
        self.eventName = eventToEdit?.title ?? ""
        self.eventDate = eventToEdit?.startDate ?? Date()
        self.selectedCurrency = eventToEdit?.currency ?? "TWD"
        self.categoryEditor = CategoryEditor(categories: categories)
        self.originalCategoryIds = Set(categories.map(\.id))
        self.discountEditor = DiscountEditor(discounts: eventToEdit?.discounts ?? [])

        // 初始化場次類型和結束日期
        self.dateType = eventToEdit?.dateType ?? .single

        // 設定結束日期：若是編輯模式使用現有值，否則預設為開始日期 +1 天
        if let existingEndDate = eventToEdit?.endDate {
            self.endDate = existingEndDate
        } else {
            let startDate = eventToEdit?.startDate ?? Date()
            self.endDate = EventDateRules.defaultEndDate(for: .multi, start: startDate) ?? startDate
        }
    }

    /// 表單載入次數（第一次 `updateDataManagers` 與之後每次 `load()`）
    private(set) var loadCount = 0

    /// 場次已有交易的日期範圍（最早、最晚的 displayDate）；`load()` 算一次，驗證日期只讀它
    @Published private(set) var transactionDateRange: ClosedRange<Date>?

    /// 設定 Repository 並載入一次；已經載入過就不重做（View 的 `onAppear` 可能重複觸發）
    func updateDataManagers(transactionDataManager: TransactionRepository, productRepository: ProductRepository,
                            bundleRepository: BundleRepository) {
        self.transactionDataManager = transactionDataManager
        self.productRepository = productRepository
        self.bundleRepository = bundleRepository
        // 已載入過：不重查；要重新讀取請呼叫 `load()`
        guard loadCount == 0 else { return }
        load()
    }

    /// 重新讀取交易與商品：交易索引、交易日期範圍、有賣過商品的類別
    func load() {
        loadCount += 1
        guard let event = editingEvent, let transactionDataManager, let productRepository else {
            transactionIndex = .empty
            transactionDateRange = nil
            categoriesWithSoldProducts = []
            return
        }
        let transactions = transactionDataManager.fetchTransactions(forEventId: event.id)
        transactionIndex = TransactionIndex(transactions: transactions)
        let dates = transactions.map(\.displayDate)
        if let first = dates.min(), let last = dates.max() {
            transactionDateRange = first...last
        } else {
            transactionDateRange = nil
        }
        let products = productRepository.fetchProducts(forEventId: event.id)
        let index = transactionIndex
        categoriesWithSoldProducts = Set(
            Dictionary(grouping: products, by: \.categoryId)
                .filter { index.hasTransaction(anyOf: $0.value.map(\.id)) }
                .keys
        )
    }

    // MARK: - 類別：交易與商品的限制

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

    /// 類別能不能刪：底下還在的商品（含已下架）都沒賣過才能刪；已刪除商品的交易不擋。
    /// 與 `EventRepository` 移除類別的守衛同一份判斷（`TransactionIndex.hasTransaction(anyOf:)`）。
    func canDeleteCategory(_ categoryId: UUID) -> Bool {
        !categoriesWithSoldProducts.contains(categoryId)
    }

    // MARK: - 類別：停用／刪除／復原的確認

    /// 處理停用操作（任何類別都能停用）
    func handleDisableAction(for categoryId: UUID) {
        alert = .confirmDisable(categoryId: categoryId)
    }

    /// 刪除類別對套餐／組合的影響（與 `EventRepository` 移除類別時同一份規則）。
    /// 商品與套餐都從 Repository 讀最新的（別頁刪商品時可能已連帶改過套餐），不用表單帶進來的場次快照。
    /// 這張表單裡已移除、尚未儲存的類別先套用，避免同一個套餐／組合重複列出、候選數算錯。
    func deletionImpact(forCategoryId categoryId: UUID) -> BundleDeletionImpact {
        guard let event = editingEvent, let productRepo = productRepository, let bundleRepository else { return .none }
        let products = productRepo.fetchProducts(forEventId: event.id)
        let bundles = bundleRepository.fetchBundles(forEventId: event.id)
        let keptCategoryIds = Set(categoryEditor.categories.map(\.id))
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

    /// 處理刪除操作：被套餐／組合使用時先列出影響；有商品時先確認；沒有商品直接刪除
    func handleDeleteAction(for category: CategoryModel) {
        let impact = deletionImpact(forCategoryId: category.id)
        if !impact.isEmpty {
            alert = .confirmDelete(
                categoryId: category.id,
                // 刪除類別「%@」和裡面的商品？
                title: String.localized("categoryDeleteImpactTitle \(category.name)"),
                message: impact.confirmationMessage(for: .category)
            )
        } else if hasProducts(for: category.id) {
            alert = .confirmDelete(
                categoryId: category.id,
                title: nil,
                // 此類別仍有產品，確定要刪除嗎？
                message: String.localized("addEventCategoryHasProducts")
            )
        } else {
            categoryEditor.removeCategory(byId: category.id)
        }
    }

    /// 處理復原操作
    func handleRestoreAction(for categoryId: UUID) {
        alert = .confirmRestore(categoryId: categoryId)
    }

    /// 確認視窗按下確認：停用、刪除或復原那個類別（一般提醒不做事）
    func confirmAlert(_ kind: AddEventAlertKind) {
        switch kind {
        case .confirmRestore(let id):
            categoryEditor.restoreCategory(byId: id)
        case .confirmDisable(let id):
            categoryEditor.disableCategory(byId: id)
        case .confirmDelete(let id, _, _):
            categoryEditor.removeCategory(byId: id)
        case .reminder:
            break
        }
    }

    // MARK: - 存檔驗證

    /// 驗證保存條件（先收進還沒按 + 的類別與折扣）
    func validateSave() -> ValidationResult {
        if let error = categoryEditor.commitPendingInput() {
            return .failure(error)
        }

        if let error = discountEditor.commitPendingInputs() {
            return .failure(error)
        }

        if categoryEditor.categories.filter({ !$0.isDisabled }).isEmpty {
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

    /// 目前日期設定違反的規則與訊息（nil 表示合法）。範圍讀 `load()` 存下的快取，不查資料庫；
    /// 規則見 `EventDateRules.validate`，傳給過別台的場次日期只能延長
    var dateViolation: (violation: EventDateViolation, message: String)? {
        let draft = buildEventForSave()
        let original = datesOnlyExtend ? editingEvent : nil
        guard let violation = EventDateRules.validate(draft, transactionRange: transactionDateRange,
                                                      onlyExtending: original) else { return nil }
        return (violation, violation.message(for: draft))
    }

    func validateDates() -> (isValid: Bool, errorMessage: String?) {
        guard let result = dateViolation else { return (true, nil) }
        return (false, result.message)
    }

    // MARK: - 共用中場次的改價提醒（規則見 `RepriceReminder`）

    /// `save()` 之後：場次共用中，且這次新增、修改或刪除了折扣，或刪掉的類別影響到套餐／組合。
    /// 表單關閉後由場次列表負責顯示提醒。
    @Published var showsRepriceReminder = false
    /// 「共用中」紀錄所在的 UserDefaults 與「現在」（改價提醒、新場次預設日期都用它），測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    /// 編輯既有場次且折扣與原本不同，並且場次共用中（結束日期以存檔後的為準）。
    func repriceReminderNeeded(saved: EventModel) -> Bool {
        RepriceReminder.isNeeded(
            original: editingEvent, saved: saved,
            eventIsShared: SharedEventRegistry.isShared(saved, today: today(), defaults: sharedDefaults)
        )
    }

    /// 這次刪掉的類別對套餐／組合的影響（與 `EventRepository` 移除類別時同一份規則），從 Repository 讀最新的商品與套餐
    func removedCategoriesImpact() -> BundleDeletionImpact {
        guard let event = editingEvent, let productRepository, let bundleRepository else { return .none }
        let removed = originalCategoryIds.subtracting(categoryEditor.categories.map(\.id))
        guard !removed.isEmpty else { return .none }
        let products = productRepository.fetchProducts(forEventId: event.id)
        return BundleDeletionImpact.impact(
            ofDeleting: Set(products.filter { removed.contains($0.categoryId) }.map(\.id)),
            bundles: bundleRepository.fetchBundles(forEventId: event.id),
            activeProductIds: Set(products.map(\.id))
        )
    }

    func save() -> EventModel {
        let saved = buildEventForSave()
        showsRepriceReminder = repriceReminderNeeded(saved: saved)
            || RepriceReminder.isNeeded(
                afterDeleting: removedCategoriesImpact(),
                eventIsShared: SharedEventRegistry.isShared(saved, today: today(), defaults: sharedDefaults)
            )
        return saved
    }

    private func buildEventForSave() -> EventModel {
        let baseEvent = editingEvent ?? EventModel(
            title: "",
            startDate: today(),
            endDate: today(),
            dateType: .single,
            createdAt: today()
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
            // ⭐ 排序在這裡做，不在新增時做（見 `DiscountEditor.tryAddDiscount`）
            discounts: discountEditor.discounts.sortedForStorage
        )
    }

    // MARK: - 畫面動作（失敗訊息一律以提醒視窗顯示）

    /// 儲存按鈕不能按：名稱空白或日期不合規則
    var isSaveDisabled: Bool {
        eventName.trimmingCharacters(in: .whitespaces).isEmpty || dateViolation != nil
    }

    /// 按儲存：通過驗證回傳要存的場次；不通過顯示提醒、回傳 nil
    func attemptSave() -> EventModel? {
        switch validateSave() {
        case .success:
            return save()
        case .failure(let error):
            showReminder(error)
            return nil
        }
    }

    /// 按 + 新增類別；失敗顯示提醒。回傳是否成功
    @discardableResult
    func addCategory() -> Bool {
        guard let error = categoryEditor.tryAddCategory() else { return true }
        showReminder(error)
        return false
    }

    /// 按 + 新增折扣；失敗顯示提醒。回傳是否成功
    @discardableResult
    func addDiscount(type: DiscountType) -> Bool {
        guard let error = discountEditor.tryAddDiscount(type: type) else { return true }
        showReminder(error)
        return false
    }

    /// 離開類別名稱輸入欄：結束編輯；名稱空白或重複時恢復原名並顯示提醒
    func endCategoryNameEditing() {
        if let error = categoryEditor.finishEditingCategory() { showReminder(error) }
    }

    /// 點類別：能改名就開始編輯並回傳 true（畫面把游標移到輸入欄）；
    /// 不能改名時顯示「已有交易紀錄」說明、回傳 false
    @discardableResult
    func tapCategory(id: UUID) -> Bool {
        guard canEditCategoryName(for: id) else {
            showCategoryEditWarning = true
            return false
        }
        showCategoryEditWarning = false
        if let error = categoryEditor.startEditingCategory(id: id) { showReminder(error) }
        return true
    }

    /// 游標移到新增類別欄：收起「已有交易紀錄」說明
    func newCategoryFieldFocused() {
        showCategoryEditWarning = false
    }

    private func showReminder(_ message: String) {
        alert = .reminder(message)
    }
}

// MARK: - Helper Enums

enum ValidationResult {
    case success
    case failure(String)
}
