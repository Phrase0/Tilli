//
//  InventoryChangeModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/23.
//
import Foundation

// MARK: - 庫存異動原因
enum InventoryChangeReason: String, Codable, CaseIterable {
    case salesOut       // 銷售出庫（正常售出商品）
    case returnIn       // 退貨入庫（客戶退貨回補庫存)
    case inventoryLoss  // 盤損/盤虧（盤點與帳面不符）
    case damaged        // 損壞報廢（破損、故障或受潮）
    case expired        // 過期銷毀（超過有效期限）
    case internalUse    // 內部領用（公司自用或樣品提供）
    case purchase       // 進貨入庫（廠商採購）
    case adjustment     // 其他調整
    case voidRestock    // 作廢回流（交易作廢時回補庫存，自動記錄）

    var displayName: String {
        switch self {
        case .salesOut: return String.localized("inventoryReasonSalesOut") // 銷售出庫
        case .returnIn: return String.localized("inventoryReasonReturnIn") // 退貨入庫
        case .inventoryLoss: return String.localized("inventoryReasonInventoryLoss") // 盤損調整
        case .damaged: return String.localized("inventoryReasonDamaged") // 損壞報廢
        case .expired: return String.localized("inventoryReasonExpired") // 過期銷毀
        case .internalUse: return String.localized("inventoryReasonInternalUse") // 內部領用
        case .purchase: return String.localized("inventoryReasonPurchase") // 進貨入庫
        case .adjustment: return String.localized("inventoryReasonAdjustment") // 其他調整
        case .voidRestock: return String.localized("inventoryReasonVoidRestock") // 作廢回流
        }
    }

    /// 是否為增加庫存的操作
    var isIncrease: Bool {
        switch self {
        case .returnIn, .purchase, .voidRestock: return true
        default: return false
        }
    }

    /// 是否為減少庫存的操作
    var isDecrease: Bool {
        switch self {
        case .salesOut, .inventoryLoss, .damaged, .expired, .internalUse: return true
        default: return false
        }
    }

    // MARK: - 靜態方法：根據庫存變化方向取得可用原因

    /// 增加庫存時可選的原因
    static var increaseReasons: [InventoryChangeReason] {
        [.purchase, .returnIn, .adjustment]
    }

    /// 減少庫存時可選的原因
    static var decreaseReasons: [InventoryChangeReason] {
        [.salesOut, .inventoryLoss, .damaged, .expired, .internalUse, .adjustment]
    }

    /// 根據庫存變化量取得可用原因（不包含 salesOut、voidRestock，因為那是自動記錄的）
    static func availableReasons(for stockDelta: Int) -> [InventoryChangeReason] {
        if stockDelta > 0 {
            // 增加庫存：進貨入庫、退貨入庫、其他調整
            return [.purchase, .returnIn, .adjustment]
        } else if stockDelta < 0 {
            // 減少庫存：盤損調整、損壞報廢、過期銷毀、內部領用、其他調整
            // 注意：不包含 salesOut，因為銷售出庫是結帳時自動記錄
            return [.inventoryLoss, .damaged, .expired, .internalUse, .adjustment]
        } else {
            return []
        }
    }
}

// MARK: - 庫存異動紀錄
struct InventoryChangeModel: Identifiable, Codable, Equatable {
    var id = UUID()
    var productId: UUID
    var change: Int                        // +10 進貨，-3 銷售
    var reason: InventoryChangeReason      // 異動原因
    var customReason: String?              // 「其他調整」時的自定義原因
    var transactionId: UUID?               // 關聯的交易 ID（銷售出庫與作廢回流時有值）
    var timestamp: Date
    var eventId: UUID?                     // 所屬場次
    var bundleId: UUID? = nil              // 來自哪個組合／套餐（銷售出庫時）
    var bundleName: String? = nil          // 組合名稱快照
    var deviceName: String = ""            // 記錄此筆的收銀裝置名稱
    var voidId: UUID? = nil                // 由哪一筆作廢產生（回補）

    /// 格式化的變化量文字（如 +10 或 -3）
    var changeText: String {
        if change >= 0 {
            return "+\(change)"
        } else {
            return "\(change)"
        }
    }

    /// 顯示用的原因名稱（若為「其他調整」且有自定義原因，則顯示自定義原因）
    var displayReasonName: String {
        if reason == .adjustment, let custom = customReason, !custom.isEmpty {
            return custom
        }
        return reason.displayName
    }
}

// MARK: - CoreData 轉換
extension InventoryChangeModel {
    init(entity: CDInventoryChangeEntity) {
        self.id = entity.id
        self.productId = entity.productId
        self.change = Int(entity.change)
        self.reason = InventoryChangeReason(rawValue: entity.reason) ?? .adjustment
        self.customReason = entity.customReason
        self.transactionId = entity.transactionId
        self.timestamp = entity.timestamp
        self.eventId = entity.eventId ?? entity.event?.id
        self.bundleId = entity.bundleId
        self.bundleName = entity.bundleName
        self.deviceName = entity.deviceName
        self.voidId = entity.voidId
    }
}
