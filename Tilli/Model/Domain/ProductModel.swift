//
//  ProductModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/6/23.
//

import Foundation

struct ProductModel: Identifiable, Hashable, Codable {
    var id: UUID = UUID()
    var eventId: UUID               // 所屬 Event 的 ID
    var name: String
    var price: Decimal
    var stock: Int                   // 初始庫存
    var categoryId: UUID
    var imageData: Data?             // 可選圖片（已由 ImageProcessor 處理成 200×200pt（×螢幕倍率）JPEG）
    var isDisabled: Bool
    var createdAt: Date = Date()     // 產品建立時間
    var sortOrder: Int = 0           // 同類別內的手動排序（管理商品頁長按拖曳）
}
