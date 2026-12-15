//
//  InventoryRules.swift
//  Tilli
//
//  庫存狀態的門檻。管理商品頁的卡片與 Excel 的庫存狀態都用這裡的值。
//

import Foundation

enum InventoryRules {
    /// 目前庫存低於這個數（含超賣的負數）就是低庫存
    static let lowStockThreshold = 3
}
