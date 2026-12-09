//
//  StockAdjustmentViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  調整庫存頁（商品詳細頁打開的整頁 sheet）。輸入與規則在 `StockAdjustmentEditor`；
//  存檔經 `ProductRepository.updateProduct(_:productModel:stockChange:)`：商品庫存與一筆異動同一次存檔，
//  失敗時都不留、留在面板顯示提醒。
//

import UIKit

@MainActor
final class StockAdjustmentViewModel: ObservableObject {
    @Published var editor: StockAdjustmentEditor
    /// 存檔失敗的訊息；有值時顯示提醒，關閉時 View 設回 nil
    @Published var saveFailedMessage: String?

    private let product: ProductModel
    /// 頁首的商品縮圖（打開時解碼一次）
    let thumbnail: UIImage?
    /// 異動時間（測試時注入）
    private let today: () -> Date

    init(product: ProductModel, today: @escaping () -> Date = { Date() }) {
        self.product = product
        self.today = today
        editor = StockAdjustmentEditor(originalStock: product.stock)
        thumbnail = product.imageData.flatMap(UIImage.init(data:))
    }

    var productName: String { product.name }

    /// 頁首的現有庫存（調整前）
    var currentStockText: String { "\(editor.originalStock)" }

    /// 超賣：頁首的現有庫存用紅字
    var isCurrentStockNegative: Bool { editor.originalStock < 0 }

    // MARK: - 顯示

    /// 變化量文字（盤點模式的差額用）：+3、−2、+0
    var deltaText: String {
        let delta = editor.stockDelta
        return delta < 0 ? "−\(-delta)" : "+\(delta)"
    }

    /// 42 → 45 件
    var previewText: String {
        String.localized("stockAdjustPreview \(editor.originalStock) \(editor.newStock)")
    }

    /// 盤點模式的差額（差 −2）；欄位空白時不顯示
    var differenceText: String? {
        guard editor.mode == .count, !editor.countText.isEmpty else { return nil }
        return String.localized("stockAdjustDifference \(deltaText)")
    }

    /// 提示行：超賣的商品優先提示（調整後要 0 件以上才能存）；否則減超過現有庫存時「最多只能減 N 件」
    var hintText: String? {
        if editor.isOversold {
            return String.localized("stockAdjustOversoldHint \(-editor.originalStock)")
        }
        if editor.newStock < 0 {
            return String.localized("stockAdjustMaxDecrease \(editor.originalStock)")
        }
        return nil
    }

    // MARK: - 存檔

    /// 不能存時回傳 false、什麼都不寫；寫入失敗時設定 `saveFailedMessage`
    @discardableResult
    func save(using productRepository: ProductRepository) -> Bool {
        guard let change = editor.change(productId: product.id, timestamp: today()) else { return false }
        var updated = product
        updated.stock = editor.newStock
        let result = productRepository.updateProduct(product.id, productModel: updated, stockChange: change)
        if case .failed(let message) = result {
            saveFailedMessage = message
            return false
        }
        return true
    }
}
