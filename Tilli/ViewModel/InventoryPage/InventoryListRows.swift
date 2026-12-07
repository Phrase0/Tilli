//
//  InventoryListRows.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  管理商品清單、套餐詳細頁成員列的顯示資料（值型別，載入或搜尋時算好一次，列只讀不算）。
//  縮圖由 `InventoryThumbnailCache` 解碼一次：同一個商品、同一份圖片資料不重新解碼
//  （原本卡片在 body 裡 `UIImage(data:)`，捲動時每格畫面都重解，是管理商品頁 lag 的原因之一）。
//

import UIKit

/// 商品列：縮圖、名稱、價格、庫存徽章（低庫存與超賣紅字；已下架一律灰字）
struct InventoryProductRowItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let priceText: String
    /// 「%lld 件」或「超賣 %lld 件」
    let stockText: String
    /// 低庫存（含超賣）且沒下架：徽章紅字＋⚠
    let showsLowStock: Bool
    let isDisabled: Bool
    let thumbnail: UIImage?

    init(product: ProductModel, currency: String, thumbnail: UIImage?) {
        let item = InventoryProductItem(id: product.id, product: product, changes: [])
        id = product.id
        name = product.name
        priceText = product.price.money(currency: currency)
        stockText = item.isOversold
            // 超賣 %lld 件
            ? String.localized("inventoryOversoldBadge \(item.oversoldCount)")
            // %lld 件
            : String.localized("inventoryChangePieceCount \(item.currentStock)")
        // 已下架的商品不提示低庫存（不會被賣）
        showsLowStock = item.isLowStock && !product.isDisabled
        isDisabled = product.isDisabled
        self.thumbnail = thumbnail
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.priceText == rhs.priceText
            && lhs.stockText == rhs.stockText && lhs.showsLowStock == rhs.showsLowStock
            && lhs.isDisabled == rhs.isDisabled && lhs.thumbnail === rhs.thumbnail
    }
}

/// 縮圖快取：同一個 id、同一份圖片資料回傳同一個 `UIImage`
final class InventoryThumbnailCache {
    private var entries: [UUID: (data: Data, image: UIImage)] = [:]

    func image(for id: UUID, data: Data?) -> UIImage? {
        guard let data else {
            entries[id] = nil
            return nil
        }
        if let cached = entries[id], cached.data == data {
            return cached.image
        }
        guard let image = UIImage(data: data) else { return nil }
        entries[id] = (data, image)
        return image
    }
}
