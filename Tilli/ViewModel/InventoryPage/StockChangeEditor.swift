//
//  StockChangeEditor.swift
//  Tilli
//
//  商品表單的庫存輸入與異動原因（值型別，由 `AddNewProductViewModel` 以 `@Published var stockEditor` 持有）。
//  新增商品：輸入的是初始庫存，記為「進貨入庫」；編輯商品：輸入的是實際剩下的數量，與原庫存的差額記一筆異動。
//

import Foundation

struct StockChangeEditor: Equatable {
    /// 庫存數量最大位數
    static let maxDigits = 9
    /// 庫存提示顯示門檻（位數）
    static let warningThreshold = 9

    /// 編輯模式的原始庫存（新增為 0）；可以是負數（超賣）
    let originalStock: Int
    /// 編輯既有商品
    let isEditing: Bool
    /// 庫存輸入欄
    var quantity: String
    /// 編輯時庫存有變化的異動原因
    var reason: InventoryChangeReason = .purchase
    /// 「其他調整」的自訂原因
    var customReason: String = ""

    /// `product` 為 nil 表示新增商品
    init(editing product: ProductModel?) {
        originalStock = product?.stock ?? 0
        isEditing = product != nil
        quantity = product.map { String($0.stock) } ?? ""
    }

    // MARK: - 輸入

    /// 整理庫存輸入：只留數字、最多 `maxDigits` 位。
    /// 手動填的是實際剩下的數量，不能是負數。超賣的商品（原本庫存為負）原值照樣顯示，一動就只剩數字。
    func formatQuantity(_ input: String) -> String {
        if originalStock < 0, input == String(originalStock) {
            return input
        }
        let digitsOnly = input.filter { $0.isNumber }
        return String(digitsOnly.prefix(Self.maxDigits))
    }

    /// 手動存檔的庫存要 ≥ 0；沒動過的超賣原值（負數）可以照原值存。
    static func isManualStockAllowed(_ newStock: Int, originalStock: Int) -> Bool {
        newStock >= 0 || newStock == originalStock
    }

    /// 可以存的庫存數量；空白、不是整數或不允許的負數為 nil
    var newStock: Int? {
        guard let value = Int(quantity), Self.isManualStockAllowed(value, originalStock: originalStock) else { return nil }
        return value
    }

    /// 編輯超賣的商品時顯示提示
    var shouldShowOversoldHint: Bool {
        isEditing && originalStock < 0
    }

    /// 庫存位數
    var stockDigits: Int {
        quantity.filter { $0.isNumber }.count
    }

    /// 是否顯示庫存輸入提示
    var shouldShowStockHint: Bool {
        stockDigits >= Self.warningThreshold
    }

    // MARK: - 異動

    /// 庫存變化量
    var stockDelta: Int {
        (Int(quantity) ?? 0) - originalStock
    }

    var stockDeltaText: String {
        stockDelta >= 0 ? "+\(stockDelta)" : "\(stockDelta)"
    }

    /// 是否顯示異動原因選擇器（編輯模式且庫存有變化）
    var shouldShowReasonPicker: Bool {
        isEditing && stockDelta != 0
    }

    /// 可選擇的異動原因（根據庫存增減方向篩選）
    var availableReasons: [InventoryChangeReason] {
        InventoryChangeReason.availableReasons(for: stockDelta)
    }

    /// 庫存變化方向改變、目前的原因不在可選清單時，改成第一個可選原因
    mutating func updateDefaultReasonIfNeeded() {
        let reasons = availableReasons
        if !reasons.contains(reason), let firstReason = reasons.first {
            reason = firstReason
        }
    }

    /// 存檔時要一起記的庫存異動：編輯 = 差額（沒變化為 nil）；新增 = 初始庫存記「進貨入庫」（0 為 nil）
    func change(productId: UUID, timestamp: Date) -> InventoryChangeModel? {
        if isEditing {
            guard stockDelta != 0 else { return nil }
            return InventoryChangeModel(
                productId: productId,
                change: stockDelta,
                reason: reason,
                customReason: reason == .adjustment ? customReason : nil,
                timestamp: timestamp
            )
        }
        let initialStock = Int(quantity) ?? 0
        guard initialStock > 0 else { return nil }
        return InventoryChangeModel(
            productId: productId,
            change: initialStock,
            reason: .purchase,
            customReason: nil,
            timestamp: timestamp
        )
    }
}
