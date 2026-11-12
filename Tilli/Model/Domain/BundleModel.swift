//
//  BundleModel.swift
//  Tilli
//
//  組合與套餐。存於 `CDEventEntity.bundlesData`（JSON）。
//

import Foundation

/// 套餐（fixed）或組合（chooseAny）。也是 `SummaryItemModel.bundleKind` 的快照值。
enum BundleKind: String, Codable, Hashable {
    case fixed
    case chooseAny
}

enum BundleMode: Codable, Hashable {
    case fixed                      // 套餐：成員全拿
    case chooseAny(count: Int)      // 組合：從候選中任選 count 個
}

struct BundleModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String
    var price: Decimal              // 套餐價／組合價
    var mode: BundleMode
    var productIds: [UUID]          // 成員（fixed）或候選（chooseAny）
    var isDisabled: Bool = false
    var createdAt: Date = Date()
    /// 同一 kind（套餐／組合）內的顯示順序（排序畫面寫入；新增時排在最後）。不影響組合的自動套用順序
    var sortOrder: Int = 0
    /// 最後一次異動時間（新增、改內容、刪除時更新）
    var updatedAt: Date = Date()
    /// 刪除標記；JSON 內保留已刪除的套餐，讀取端只看 `deletedAt == nil` 的
    var deletedAt: Date?
    /// 照片最後一次更換的時間；`BundleImageView` 靠它在換照片後重讀檔
    var imageUpdatedAt: Date?

    /// 由 mode 推導，不另外存
    var kind: BundleKind {
        switch mode {
        case .fixed: return .fixed
        case .chooseAny: return .chooseAny
        }
    }

    /// fixed → 成員數；chooseAny → N
    var requiredCount: Int {
        switch mode {
        case .fixed: return productIds.count
        case .chooseAny(let count): return count
        }
    }
}

extension BundleModel {
    private enum CodingKeys: String, CodingKey {
        case id, name, price, mode, productIds, isDisabled, createdAt, sortOrder, updatedAt, deletedAt, imageUpdatedAt
    }

    /// 合成的 Decodable 不套用屬性預設值，缺 key 會整份解不出來，所以手寫。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        price = try c.decode(Decimal.self, forKey: .price)
        mode = try c.decode(BundleMode.self, forKey: .mode)
        productIds = try c.decode([UUID].self, forKey: .productIds)
        isDisabled = try c.decodeIfPresent(Bool.self, forKey: .isDisabled) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        imageUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .imageUpdatedAt)
    }
}

extension Sequence where Element == BundleModel {
    /// 套餐／組合的顯示順序（唯一比較實作）：sortOrder → 建立時間 → id。
    /// 只影響顯示；組合的自動套用順序由 `ComboApplier` 自己決定
    func sortedForDisplay() -> [BundleModel] {
        sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }
}

extension BundleModel {
    /// 複製場次用：換新 bundle id，productIds 依對照表換成新商品 id；任一成員不在對照表 → nil。
    /// 保留名稱／價格／mode／停用狀態／createdAt／sortOrder（維持列表順序）。
    func remapped(productIdMap: [UUID: UUID]) -> BundleModel? {
        var newProductIds: [UUID] = []
        for oldId in productIds {
            guard let newId = productIdMap[oldId] else { return nil }
            newProductIds.append(newId)
        }
        var copy = self
        copy.id = UUID()
        copy.updatedAt = Date()
        copy.deletedAt = nil
        copy.productIds = newProductIds
        return copy
    }
}
