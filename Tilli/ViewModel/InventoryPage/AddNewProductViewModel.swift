//
//  AddNewProductViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/6/23.
//

import SwiftUI
import Foundation

class AddNewProductViewModel: ObservableObject {

    // MARK: - 輸入限制常數
    /// 價格最大整數位數
    static let priceMaxIntegerDigits = 10
    /// 庫存數量最大位數
    static let stockMaxDigits = 9
    /// 價格提示顯示門檻（整數位數）
    static let priceWarningThreshold = 10
    /// 庫存提示顯示門檻（位數）
    static let stockWarningThreshold = 9

    // MARK: - 輸入 Event
    let event: EventModel

    // MARK: - 編輯欄位狀態綁定
    @Published var name: String = ""
    @Published var price: String = ""
    @Published var quantity: String = ""
    @Published var selectedCategoryID: UUID?
    
    // MARK: - 圖片選擇
    @Published var image: UIImage? {
        didSet {
            if isInitialized { imageChanged = true }
        }
    }
    @Published var showImagePicker = false
    var imageChanged = false
    private var isInitialized = false
    
    // MARK: - UI 驗證狀態
    @Published var showValidationError = false
    @Published var showDuplicateNameAlert = false
    @Published var duplicateNameMessage = ""
    @Published var showSaveFailedAlert = false
    @Published var saveFailedMessage = ""

    // MARK: - 共用中場次的改價提醒（匯出或匯入過、還沒結束的場次改了收款金額相關設定時，提醒重新傳給對方）
    /// 存檔成功後：場次共用中，且這次改了既有商品的單價。表單關閉後由上一頁負責顯示提醒。
    @Published var showsRepriceReminder = false
    /// 「共用中」紀錄所在的 UserDefaults 與「今天」，測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    // MARK: - 庫存異動相關
    @Published var stockChangeReason: InventoryChangeReason = .purchase
    @Published var customChangeReason: String = ""

    var editingProduct: ProductModel?

    /// 原始庫存（編輯模式用於計算變化量）
    private(set) var originalStock: Int = 0
    
    // MARK: - 用於獲取最新狀態的 DataManager
    private var transactionDataManager: TransactionRepository?

    /// 交易索引（建立一次，之後都是 Set.contains）
    private var transactionIndex: TransactionIndex = .empty
    
    // MARK: - 計算屬性
    var sortedCategories: [CategoryModel] {
        event.categories.active
    }

    var selectedCategory: CategoryModel? {
        guard let id = selectedCategoryID else { return nil }
        return sortedCategories.first(where: { $0.id == id })
    }

    var pricePlaceholder: String {
        let currency = Currency(rawValue: event.currency) ?? .twd
        return "\(currency.symbol) 0"
    }
    
    /// 當前幣別
    var currentCurrency: Currency {
        return Currency(rawValue: event.currency) ?? .twd
    }

    /// 產品名稱字數上限
    var productNameMaxLength: Int {
        return TextHelper.productNameLimit
    }

    /// 產品名稱剩餘字數
    var productNameRemainingCharacters: Int {
        return TextHelper.remainingCharacters(for: name, limit: TextHelper.productNameLimit)
    }

    /// 截斷產品名稱至上限
    func enforceProductNameLimit() {
        name = TextHelper.truncateToLimit(name, limit: TextHelper.productNameLimit)
    }

    /// 當前幣別是否支持小數點
    var supportsDecimal: Bool {
        return currentCurrency.decimalPlaces > 0
    }
    
    /// 當前幣別的小數位數
    var maxDecimalPlaces: Int {
        return currentCurrency.decimalPlaces
    }

    // MARK: - 價格輸入提示相關

    /// 價格整數部分位數
    var priceIntegerDigits: Int {
        let components = price.components(separatedBy: ".")
        return components[0].filter { $0.isNumber }.count
    }

    /// 價格小數部分位數
    var priceDecimalDigits: Int {
        let components = price.components(separatedBy: ".")
        guard components.count > 1 else { return 0 }
        return components[1].filter { $0.isNumber }.count
    }

    /// 是否顯示價格輸入提示
    var shouldShowPriceHint: Bool {
        if supportsDecimal {
            // 有小數幣別：整數達 8 位或小數達 2 位時顯示
            return priceIntegerDigits >= Self.priceWarningThreshold || priceDecimalDigits >= maxDecimalPlaces
        } else {
            // 無小數幣別：整數達 8 位時顯示
            return priceIntegerDigits >= Self.priceWarningThreshold
        }
    }

    /// 價格提示文字
    var priceHintText: String {
        if supportsDecimal {
            return String.localized("addProductPriceHintDecimal")
        } else {
            return String.localized("addProductPriceHintInteger")
        }
    }

    // MARK: - 庫存輸入提示相關

    /// 庫存位數
    var stockDigits: Int {
        return quantity.filter { $0.isNumber }.count
    }

    /// 是否顯示庫存輸入提示
    var shouldShowStockHint: Bool {
        return stockDigits >= Self.stockWarningThreshold
    }

    /// 庫存提示文字
    var stockHintText: String {
        return String.localized("addProductStockHint")
    }
    
    /// 驗證並格式化價格輸入（共用 MoneyHelper.sanitizeInput）
    func validateAndFormatPrice(_ input: String) -> String {
        MoneyHelper.sanitizeInput(input, currency: currentCurrency, maxIntegerDigits: Self.priceMaxIntegerDigits)
    }

    /// 驗證並格式化庫存數量輸入。
    /// 原本庫存為負數（超賣）時，開頭可以保留一個負號，讓使用者看到原值並改成實際數量。
    func validateAndFormatQuantity(_ input: String) -> String {
        // 只保留數字
        let digitsOnly = input.filter { $0.isNumber }
        let sign = originalStock < 0 && input.hasPrefix("-") ? "-" : ""

        // 限制位數
        if digitsOnly.count > Self.stockMaxDigits {
            return sign + String(digitsOnly.prefix(Self.stockMaxDigits))
        }

        return sign + digitsOnly
    }
    
    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !price.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Decimal(string: price) != nil &&
        !quantity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Int(quantity) != nil &&
        selectedCategory != nil // 直接使用 selectedCategory 而不是 selectedCategoryID
    }
    
    /// 檢查編輯中的產品是否有交易記錄（限制編輯）
    var isEditingWithTransaction: Bool {
        guard let product = editingProduct else { return false }
        return hasTransaction(for: product.id)
    }

    // MARK: - 庫存異動計算屬性

    /// 庫存變化量
    var stockDelta: Int {
        let newStock = Int(quantity) ?? 0
        return newStock - originalStock
    }

    var stockDeltaText: String {
        stockDelta >= 0 ? "+\(stockDelta)" : "\(stockDelta)"
    }

    /// 是否顯示異動原因選擇器（編輯模式且庫存有變化）
    var shouldShowReasonPicker: Bool {
        editingProduct != nil && stockDelta != 0
    }

    /// 可選擇的異動原因（根據庫存增減方向篩選）
    var availableReasons: [InventoryChangeReason] {
        InventoryChangeReason.availableReasons(for: stockDelta)
    }

    /// 更新預設的異動原因（當庫存變化方向改變時）
    func updateDefaultReasonIfNeeded() {
        let reasons = availableReasons
        // 如果當前選擇的原因不在可用列表中，自動切換到第一個可用原因
        if !reasons.contains(stockChangeReason), let firstReason = reasons.first {
            stockChangeReason = firstReason
        }
    }

    // MARK: - 初始化
    init(event: EventModel,
         productToEdit: ProductModel? = nil) {

        self.event = event
        self.editingProduct = productToEdit
        
        // 設置預設選中第一個啟用的類別
        self.selectedCategoryID = sortedCategories.first?.id

        // 如果有編輯的產品，填入現有資料
        if let product = editingProduct {
            self.name = product.name
            // 使用新的轉換方法，避免精度丟失
            let currency = Currency(rawValue: event.currency) ?? .twd
            self.price = MoneyHelper.toEditableString(product.price, currency: currency)
            self.quantity = String(product.stock)
            self.selectedCategoryID = product.categoryId
            // optional 欄位
            self.image = product.image
            // 記錄原始庫存（用於計算變化量）
            self.originalStock = product.stock
        }
        isInitialized = true
    }

    // MARK: - 更新 DataManager 引用
    /// 更新 DataManager 引用，並建立一次交易索引
    func updateDataManagers(transactionDataManager: TransactionRepository) {
        self.transactionDataManager = transactionDataManager
        self.transactionIndex = TransactionIndex(
            transactions: transactionDataManager.fetchTransactions(forEventId: event.id)
        )
    }

    // MARK: - 交易檢查邏輯
    /// 檢查產品是否有交易記錄（唯一答案來源是 `TransactionIndex`）
    func hasTransaction(for productId: UUID? = nil) -> Bool {
        guard let productId else { return transactionIndex.hasAnyTransaction }
        return transactionIndex.hasTransaction(productId: productId)
    }
    
    // MARK: - 確保選中的類別是有效的
    func ensureValidCategorySelection() {
        if selectedCategory == nil {
            selectedCategoryID = sortedCategories.first?.id
        }
    }
    
    // MARK: - 依表單建立 ProductModel
    func createProductIfValid() -> ProductModel? {
        ensureValidCategorySelection()
        
        guard let category = selectedCategory,
              let priceValue = Decimal(string: price),
              let quantityValue = Int(quantity),
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        
        let processedImageData = image.flatMap {
            ImageProcessor.processForLocal($0, type: .thumbnail)
        }

        if let editing = editingProduct {
            // 編輯模式：檢查是否有交易記錄
            if hasTransaction(for: editing.id) {
                // 有交易記錄時，保持原有的名稱、價格和類別不變
                return ProductModel(
                    id: editing.id,                    // 保留原 ID
                    eventId: editing.eventId,      // 保留原 eventId
                    name: editing.name,                // 保持原名稱
                    price: editing.price,              // 保持原價格
                    stock: quantityValue,              // 允許更新庫存
                    categoryId: editing.categoryId,    // 保持原類別 ID
                    imageData: processedImageData,     // 允許更新圖片
                    isDisabled: editing.isDisabled,
                    sortOrder: editing.sortOrder       // 保持原排序（編輯不影響排序）
                )
            } else {
                // 無交易記錄時，允許更新所有欄位
                return ProductModel(
                    id: editing.id,                    // 保留原 ID
                    eventId: editing.eventId,      // 保留原 eventId
                    name: name,                        // 允許更新名稱
                    price: priceValue,                 // 允許更新價格
                    stock: quantityValue,              // 允許更新庫存
                    categoryId: category.id,           // 允許更新類別 ID
                    imageData: processedImageData,     // 允許更新圖片
                    isDisabled: editing.isDisabled,
                    sortOrder: editing.sortOrder       // 保持原排序（編輯不影響排序）
                )
            }
        } else {
            // 新增模式
            return ProductModel(
                eventId: event.id,
                name: name,
                price: priceValue,
                stock: quantityValue,
                categoryId: category.id,
                imageData: processedImageData,
                isDisabled: false
            )
        }
    }
    
    // MARK: - 改價提醒判斷

    /// 編輯既有商品且單價與原本不同，並且這個場次共用中。新增商品、改名、改圖、調庫存都不算。
    func repriceReminderNeeded(for saved: ProductModel) -> Bool {
        guard let editing = editingProduct, saved.price != editing.price else { return false }
        return SharedEventRegistry.isShared(event, today: today(), defaults: sharedDefaults)
    }

    // MARK: - 檢查產品名稱重複
    func checkDuplicateName(using productRepository: ProductRepository) -> Bool {
        guard let selectedCategory = selectedCategory,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let excludingId = editingProduct?.id // 編輯模式時排除自己
        
        // 取得該 Event 下所有產品
        let allProducts = productRepository.fetchProducts(forEventId: event.id)
        
        // 檢查同一個 Category 內是否有同名產品
        let isDuplicate = allProducts.contains { product in
            product.categoryId == selectedCategory.id &&
            product.name == trimmedName &&
            product.id != excludingId
        }
        
        if isDuplicate {
            duplicateNameMessage = String.localized("addProductDuplicateMessage \(selectedCategory.name) \(trimmedName)")
            showDuplicateNameAlert = true
        }
        
        return isDuplicate
    }
    
    // MARK: - 儲存動作

    /// 商品與庫存異動在同一次存檔完成（由 `ProductRepository` 負責）；失敗時都不留，跳出「儲存失敗」並留在頁面。
    func save(using productRepository: ProductRepository) -> Bool {
        // 先檢查名稱重複
        if checkDuplicateName(using: productRepository) {
            return false
        }

        guard let product = createProductIfValid() else {
            showValidationError = true
            return false
        }

        if editingProduct != nil {
            // 編輯模式 → 更新產品；庫存有變化就一起記錄異動
            let stockChange = stockDelta != 0
                ? InventoryChangeModel(
                    productId: product.id,
                    change: stockDelta,
                    reason: stockChangeReason,
                    customReason: stockChangeReason == .adjustment ? customChangeReason : nil,
                    timestamp: Date()
                )
                : nil
            let updateResult = productRepository.updateProduct(
                product.id, productModel: product, stockChange: stockChange
            )
            if case .failed(let message) = updateResult {
                saveFailedMessage = message
                showSaveFailedAlert = true
                return false
            }
            showsRepriceReminder = repriceReminderNeeded(for: product)
        } else {
            // 新增模式 → 新增產品；初始庫存記為「進貨入庫」
            let initialStock = Int(quantity) ?? 0
            let initialChange = initialStock > 0
                ? InventoryChangeModel(
                    productId: product.id,
                    change: initialStock,
                    reason: .purchase,
                    customReason: nil,
                    timestamp: Date()
                )
                : nil
            guard productRepository.addProduct(
                to: product.categoryId, productModel: product, initialChange: initialChange
            ) else {
                // 儲存失敗，請再試一次
                saveFailedMessage = String.localized("productSaveFailed")
                showSaveFailedAlert = true
                return false
            }
        }
        return true
    }

    // MARK: - 處理圖片選擇
    func selectImage() {
        showImagePicker = true
    }

    /// 清除圖片暫存狀態，每次開啟頁面時重置
    func clearImageTempState() {
        // 永遠重置為原始狀態，不保留暫存
        if let editingProduct = editingProduct {
            // 編輯模式：重置為產品原始圖片
            image = editingProduct.image
        } else {
            // 新增模式：清除圖片
            image = nil
        }
        imageChanged = false
    }
}
