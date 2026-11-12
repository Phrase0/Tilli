//
//  EventJSONRecords.swift
//  Tilli
//
//  場次內以 JSON 存放的套餐、折扣的讀寫（唯一實作）。
//  JSON 內保留已刪除的項目（`deletedAt != nil`）；所有讀取端只看未刪除的，
//  寫入端跟已存的 JSON 比對：新清單沒有的項目標 `deletedAt`，內容有變的更新 `updatedAt`。
//

import Foundation

/// JSON 內可軟刪除的項目（套餐、折扣）
protocol SoftDeletableRecord: Identifiable, Equatable, Codable where ID == UUID {
    var updatedAt: Date { get set }
    var deletedAt: Date? { get set }
}

extension BundleModel: SoftDeletableRecord {}
extension DiscountModel: SoftDeletableRecord {}

extension Sequence where Element: SoftDeletableRecord {
    /// 只留未刪除的
    var activeRecords: [Element] { filter { $0.deletedAt == nil } }
}

enum EventJSONRecords {

    /// 解碼；沒有資料或解碼失敗回傳空陣列
    static func decode<T: Decodable>(_ type: T.Type, from data: Data?) -> [T] {
        guard let data, let decoded = try? JSONDecoder().decode([T].self, from: data) else { return [] }
        return decoded
    }

    /// 以新的「未刪除清單」更新已存的清單：
    /// - 已存、新清單沒有（且尚未刪除）→ `deletedAt = now`、`updatedAt = now`，留在結果裡
    /// - 內容有變 → `updatedAt = now`；新增的項目 `updatedAt = now`
    /// - 已刪除的項目原樣保留（新清單同 id 的項目忽略）
    /// 結果順序：新清單在前，已刪除的在後。
    static func merged<T: SoftDeletableRecord>(stored: [T], active: [T], now: Date) -> [T] {
        let storedById = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let activeIds = Set(active.map(\.id))
        var result: [T] = []

        for var item in active {
            if let old = storedById[item.id] {
                if old.deletedAt != nil { continue }
                var comparable = item
                comparable.updatedAt = old.updatedAt
                comparable.deletedAt = nil
                item.updatedAt = comparable == old ? old.updatedAt : now
                item.deletedAt = nil
            } else {
                item.updatedAt = now
                item.deletedAt = nil
            }
            result.append(item)
        }
        for var old in stored where !activeIds.contains(old.id) {
            if old.deletedAt == nil {
                old.deletedAt = now
                old.updatedAt = now
            }
            result.append(old)
        }
        return result
    }
}

extension CDEventEntity {
    /// 含已刪除的全部套餐（寫入比對用）
    var storedBundles: [BundleModel] { EventJSONRecords.decode(BundleModel.self, from: bundlesData) }
    /// 未刪除的套餐（守衛與讀取用）
    var activeBundles: [BundleModel] { storedBundles.activeRecords }
    /// 含已刪除的全部折扣（寫入比對用）
    var storedDiscounts: [DiscountModel] { EventJSONRecords.decode(DiscountModel.self, from: discountsData) }
    var activeDiscounts: [DiscountModel] { storedDiscounts.activeRecords }
}
