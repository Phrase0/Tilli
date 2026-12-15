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
    /// 價格提示顯示門檻（整數位數）
    static let priceWarningThreshold = 10

    // MARK: - 輸入（都來自場次工作區的 `EventDataSource`，表單開啟時的快照）
    let event: EventModel
    /// 場次未刪除的類別（依 sortOrder）
    let categories: [CategoryModel]
    /// 場次未刪除的商品（同名檢查用）
    let products: [ProductModel]
    /// 場次的交易索引（含作廢的交易；決定名稱、類別能不能改）
    let transactionIndex: TransactionIndex

    // MARK: - 編輯欄位狀態綁定
    @Published var name: String = ""
    @Published var price: String = ""
    @Published var selectedCategoryID: UUID?
    /// 新增商品的初始庫存（編輯商品沒有庫存欄）
    @Published var stockEditor = StockChangeEditor()

    // MARK: - 圖片選擇
    @Published var image: UIImage?
    @Published var showImagePicker = false

    // MARK: - UI 驗證狀態
    @Published var showValidationError = false
    @Published var showDuplicateNameAlert = false
    @Published var duplicateNameMessage = ""
    @Published var showSaveFailedAlert = false
    @Published var saveFailedMessage = ""

    // MARK: - 共用中場次的改價提醒（規則見 `RepriceReminder`）
    /// 存檔成功後：場次共用中，且這次改了既有商品的單價。表單關閉後由上一頁負責顯示提醒。
    @Published var showsRepriceReminder = false
    /// 「共用中」紀錄所在的 UserDefaults 與「現在」（改價提醒、庫存異動時間都用它），測試時注入
    var sharedDefaults: UserDefaults = .standard
    var today: () -> Date = { Date() }

    var editingProduct: ProductModel?

    /// 編輯既有商品（沒有庫存欄）
    var isEditing: Bool { editingProduct != nil }

    // MARK: - 計算屬性
    var sortedCategories: [CategoryModel] {
        categories.active
    }

    var selectedCategory: CategoryModel? {
        guard let id = selectedCategoryID else { return nil }
        return sortedCategories.first(where: { $0.id == id })
    }

    /// 類別選單上顯示的文字：選中類別的名稱，沒選時顯示「選擇類別」
    var selectedCategoryLabel: String {
        selectedCategory?.name ?? String.localized("addProductCategoryPlaceholder")
    }

    var pricePlaceholder: String {
        let currency = event.currencyValue
        return "\(currency.symbol) 0"
    }
    
    /// 當前幣別
    var currentCurrency: Currency {
        return event.currencyValue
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

    /// 驗證並格式化價格輸入（共用 MoneyHelper.sanitizeInput）
    func validateAndFormatPrice(_ input: String) -> String {
        MoneyHelper.sanitizeInput(input, currency: currentCurrency, maxIntegerDigits: Self.priceMaxIntegerDigits)
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !price.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        Decimal(string: price) != nil &&
        (editingProduct != nil || stockEditor.newStock != nil) &&
        selectedCategory != nil // 直接使用 selectedCategory 而不是 selectedCategoryID
    }
    
    /// 編輯中的商品有交易時，名稱和類別不能改（價格、圖片照常可改）
    var isNameAndCategoryLocked: Bool {
        guard let product = editingProduct else { return false }
        return transactionIndex.hasTransaction(productId: product.id)
    }

    // MARK: - 初始化
    init(event: EventModel,
         categories: [CategoryModel] = [],
         products: [ProductModel],
         transactionIndex: TransactionIndex,
         productToEdit: ProductModel? = nil) {

        self.event = event
        self.categories = categories
        self.products = products
        self.transactionIndex = transactionIndex
        self.editingProduct = productToEdit

        // 設置預設選中第一個啟用的類別
        self.selectedCategoryID = sortedCategories.first?.id

        // 如果有編輯的產品，填入現有資料
        if let product = editingProduct {
            self.name = product.name
            // 使用新的轉換方法，避免精度丟失
            let currency = event.currencyValue
            self.price = MoneyHelper.toEditableString(product.price, currency: currency)
            self.selectedCategoryID = product.categoryId
            // optional 欄位
            self.image = product.imageData.flatMap(UIImage.init(data:))
        }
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
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        
        let processedImageData = image.flatMap {
            ImageProcessor.processForLocal($0, type: .thumbnail)
        }

        if let editing = editingProduct {
            // 編輯模式：檢查是否有交易記錄
            // 有交易時名稱、類別維持原值；價格、圖片照表單更新；庫存不在表單裡，維持原值
            let locked = isNameAndCategoryLocked
            return ProductModel(
                id: editing.id,
                eventId: editing.eventId,
                name: locked ? editing.name : name,
                price: priceValue,
                stock: editing.stock,
                categoryId: locked ? editing.categoryId : category.id,
                imageData: processedImageData,
                isDisabled: editing.isDisabled,
                sortOrder: editing.sortOrder       // 編輯不影響排序
            )
        } else {
            // 新增模式
            guard let quantityValue = stockEditor.newStock else { return nil }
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
        RepriceReminder.isNeeded(
            original: editingProduct, saved: saved,
            eventIsShared: SharedEventRegistry.isShared(event, today: today(), defaults: sharedDefaults)
        )
    }

    // MARK: - 檢查產品名稱重複
    /// 同一類別內有同名的未刪除商品（編輯時排除自己）就跳出提醒並回傳 true
    func checkDuplicateName() -> Bool {
        guard let selectedCategory = selectedCategory,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let excludingId = editingProduct?.id // 編輯模式時排除自己
        
        // 檢查同一個 Category 內是否有同名產品
        let isDuplicate = products.contains { product in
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

    /// 新增商品：商品與初始庫存異動在同一次存檔完成（由 `ProductRepository` 負責）；編輯商品不改庫存、不記異動。
    /// 失敗時都不留，跳出「儲存失敗」並留在頁面。
    func save(using productRepository: ProductRepository) -> Bool {
        // 先檢查名稱重複
        if checkDuplicateName() {
            return false
        }

        guard let product = createProductIfValid() else {
            showValidationError = true
            return false
        }

        if editingProduct != nil {
            let updateResult = productRepository.updateProduct(product.id, productModel: product)
            if case .failed(let message) = updateResult {
                saveFailedMessage = message
                showSaveFailedAlert = true
                return false
            }
            showsRepriceReminder = repriceReminderNeeded(for: product)
        } else {
            // 初始庫存記為「進貨入庫」
            let initialChange = stockEditor.change(productId: product.id, timestamp: today())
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
            image = editingProduct.imageData.flatMap(UIImage.init(data:))
        } else {
            // 新增模式：清除圖片
            image = nil
        }
    }
}
