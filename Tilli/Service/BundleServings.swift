//
//  BundleServings.swift
//  Tilli
//
//  套餐份數、組合組數的唯一實作：交易明細頁與報表都從交易快照的列算出來。
//  傳入的 `items` 是同一筆交易裡同一個 `bundleId` 的列。
//

import Foundation

enum BundleServings {

    /// 套餐份數：結帳時寫進每個成員列的 `bundleGroupCount`。
    /// 沒有快照（成員重複的套餐只有一列時無法從數量推得份數，所以一律寫快照）就取成員列 `quantity` 的最小值。沒有列回傳 0。
    static func fixedServings(of items: [SummaryItemModel]) -> Int {
        items.lazy.compactMap(\.bundleGroupCount).first ?? items.map(\.quantity).min() ?? 0
    }

    /// 組合組數：涵蓋列每列都帶同一個 `bundleGroupCount`，只取一次。沒有組數快照回傳 nil。
    static func comboGroups(of items: [SummaryItemModel]) -> Int? {
        items.lazy.compactMap(\.bundleGroupCount).first
    }
}
