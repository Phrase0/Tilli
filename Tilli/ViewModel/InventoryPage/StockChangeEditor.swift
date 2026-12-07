//
//  StockChangeEditor.swift
//  Tilli
//
//  新增商品表單的初始庫存輸入（值型別，由 `AddNewProductViewModel` 以 `@Published var stockEditor` 持有）。
//  初始庫存記為「進貨入庫」。編輯商品沒有庫存欄：庫存只從商品詳細頁的調整面板改（`StockAdjustmentEditor`）。
//

import Foundation

struct StockChangeEditor: Equatable {
    /// 庫存數量最大位數
    static let maxDigits = StockAdjustmentEditor.maxDigits
    /// 庫存提示顯示門檻（位數）
    static let warningThreshold = 9

    /// 庫存輸入欄
    var quantity = ""

    // MARK: - 輸入

    /// 整理庫存輸入：只留數字、最多 `maxDigits` 位（初始庫存不能是負數）
    func formatQuantity(_ input: String) -> String {
        String(input.filter(\.isNumber).prefix(Self.maxDigits))
    }

    /// 可以存的初始庫存；空白、不是整數或負數為 nil
    var newStock: Int? {
        guard let value = Int(quantity), value >= 0 else { return nil }
        return value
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

    /// 存檔時要一起記的初始庫存異動（記「進貨入庫」；0 為 nil）
    func change(productId: UUID, timestamp: Date) -> InventoryChangeModel? {
        guard let initialStock = newStock, initialStock > 0 else { return nil }
        return InventoryChangeModel(
            productId: productId,
            change: initialStock,
            reason: .purchase,
            customReason: nil,
            timestamp: timestamp
        )
    }
}
