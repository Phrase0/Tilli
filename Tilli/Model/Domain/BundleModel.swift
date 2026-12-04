//
//  BundleModel.swift
//  Tilli
//
//  組合與套餐，存於 `CDBundleEntity`（依 `eventId` 屬於場次；對應見 `CDBundleEntity+Mapping.swift`）。
//  不直接寫進 JSON：備份檔用 `BundleRecord`（`BackupSnapshot.swift`）。
//

import Foundation

/// 套餐（fixed）或組合（chooseAny）。也是 `SummaryItemModel.bundleKind` 的快照值。
enum BundleKind: String, Codable, Hashable {
    case fixed
    case chooseAny
}

enum BundleMode: Hashable {
    case fixed                      // 套餐：成員全拿
    case chooseAny(count: Int)      // 組合：從候選中任選 count 個

    /// 由種類與 N 組回 mode（`CDBundleEntity`、`BundleRecord` 共用）；fixed 不看 `requiredCount`
    init(kind: BundleKind, requiredCount: Int) {
        switch kind {
        case .fixed: self = .fixed
        case .chooseAny: self = .chooseAny(count: requiredCount)
        }
    }

    /// 存檔用的 N：chooseAny 的 N，fixed 存 0
    var storedRequiredCount: Int {
        switch self {
        case .fixed: return 0
        case .chooseAny(let count): return count
        }
    }
}

struct BundleModel: Identifiable, Hashable {
    var id: UUID = UUID()
    var name: String
    var price: Decimal              // 套餐價／組合價
    var mode: BundleMode
    var productIds: [UUID]          // 成員（fixed）或候選（chooseAny）
    var isDisabled: Bool = false
    var createdAt: Date = Date()
    /// 同一 kind（套餐／組合）內的顯示順序（排序畫面寫入；新增時排在最後）。不影響組合的自動套用順序
    var sortOrder: Int = 0
    /// 照片最後一次更換的時間
    var imageUpdatedAt: Date?
    /// 套餐照片（`CDBundleEntity.imageData`）
    var imageData: Data? = nil
    /// 軟刪除時間，nil = 未刪除（`CDBundleEntity.deletedAt`，只由 `BundleRepository.softDelete` 與備份匯入寫）
    var deletedAt: Date? = nil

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
        copy.productIds = newProductIds
        return copy
    }

    /// 成員名稱（「大福、抹茶、紅豆」），依 `productIds` 順序；在 `products` 找不到的成員略過
    func memberNames(in products: [ProductModel]) -> String {
        productIds
            .compactMap { id in products.first { $0.id == id }?.name }
            .joinedAsList()
    }
}
