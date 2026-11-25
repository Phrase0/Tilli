
//
//  EventModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/4/23.
//
import SwiftUI

struct EventModel: Identifiable, Codable, Hashable {
    var id = UUID()
    var title: String                   // 場次名稱，例如「2025/08/01 花博市集」
    var startDate: Date                 // 場次開始日期（必填）
    var endDate: Date?                  // 場次結束日期（可選，nil 表示無限期）
    var dateType: EventDateType       // 場次類型：單日/多日/無限期
    var categories: [CategoryModel]     // 類別選單，用於過濾商品或報表
    var createdAt: Date                 // 場次建立時間
    var currency: String = "TWD"        // 場次使用的幣別，預設為台幣
    var discounts: [DiscountModel] = [] // 場次可用的折扣選項
    var bundles: [BundleModel] = []     // 場次的組合與套餐
    var deletedAt: Date? = nil          // 軟刪除時間（nil 表示未刪除）
    var ownership = Ownership()         // 擁有者（§9.2）；寫入 CoreData 由 Repository／匯入處理，`update(from:)` 不動它

    /// 這台能不能改這個場次的設定（spec §9.7）
    var isOwnedByThisDevice: Bool { ownership.isOwnedByThisDevice }

    /// 不是這台擁有時，場次卡片上的標籤：「來自 X」；換機交出去的是「已交給新手機」
    var ownerLabel: String? {
        guard !isOwnedByThisDevice else { return nil }
        guard let name = ownership.deviceName, !name.isEmpty else {
            // 已交給新手機
            return String.localized("ownershipHandedOver")
        }
        // 來自 %@
        return String.localized("ownershipFrom \(name)")
    }

    // 計算屬性：顯示用的日期（= startDate）
    var displayDate: Date {
        return startDate
    }

    var displayTimeInfo: String {
        switch dateType {
        case .single:
            return DateFormatter.dateWithWeekday.string(from: startDate)
        case .multi:
            guard let endDate = endDate else { return DateFormatter.dateWithWeekday.string(from: startDate) }
            return "\(DateFormatter.dateWithWeekday.string(from: startDate)) - \(DateFormatter.dateWithWeekday.string(from: endDate))"
        case .permanent:
            return "\(DateFormatter.dateWithWeekday.string(from: startDate)) ∞"
        }
    }

    // 計算屬性：日期範圍字串
    var displayDateRange: String {
        switch dateType {
        case .single:
            return DateFormatter.standardDate.string(from: startDate)
        case .multi:
            guard let endDate = endDate else { return DateFormatter.standardDate.string(from: startDate) }
            return "\(DateFormatter.standardDate.string(from: startDate)) - \(DateFormatter.standardDate.string(from: endDate))"
        case .permanent:
            // yyyy/MM/dd 起
            return String.localized("eventDisplayDateSince \(DateFormatter.standardDate.string(from: startDate))")
        }
    }

    // 計算屬性：場次天數（僅多日場次有值）
    var dayCount: Int? {
        guard dateType == .multi, let end = endDate else { return nil }
        return Calendar.current.dateComponents([.day], from: startDate, to: end).day! + 1
    }

    // 計算屬性：場次是否在進行中
    var isActive: Bool {
        let today = Date()
        if let end = endDate {
            return today >= startDate && today <= end
        } else {
            return today >= startDate  // 無限期永遠 active（只要已開始）
        }
    }

    // 計算屬性：場次狀態
    var status: EventStatus {
        let today = Calendar.current.startOfDay(for: Date())
        let start = Calendar.current.startOfDay(for: startDate)

        switch dateType {
        case .single, .multi:
            if let end = endDate {
                let endDay = Calendar.current.startOfDay(for: end)
                if today < start {
                    return .upcoming
                } else if today > endDay {
                    return .completed
                } else {
                    return .ongoing
                }
            } else {
                // single 類型理論上不應該沒有 endDate，但為了安全處理
                if today < start {
                    return .upcoming
                } else if today == start {
                    return .ongoing
                } else {
                    return .completed
                }
            }

        case .permanent:
            if today < start {
                return .upcoming
            } else {
                return .ongoing  // 永遠不會變成 completed
            }
        }
    }
}

enum EventDateType: String, Codable, Hashable {
    case single      // 單日場次
    case multi       // 多日場次
    case permanent   // 無限期場次
}

enum EventStatus: String, Codable {
    case ongoing
    case completed
    case upcoming

    var color: Color {
        switch self {
        case .ongoing: return DesignSystem.ColorToken.marketGreenLight
        case .completed: return DesignSystem.ColorToken.quietFill
        case .upcoming: return DesignSystem.ColorToken.quietFill
        }
    }

    var textColor: Color {
        switch self {
        case .ongoing: return DesignSystem.ColorToken.marketGreen
        case .completed: return DesignSystem.ColorToken.muted
        case .upcoming: return DesignSystem.ColorToken.muted
        }
    }

    var localizedDescription: String {
        switch self {
        case .ongoing:
            // 進行中
            return String.localized("eventStatusOngoing")
        case .completed:
            // 已結束
            return String.localized("eventStatusCompleted")
        case .upcoming:
            // 未開始
            return String.localized("eventStatusUpcoming")
        }
    }
}

// MARK: - CoreData 轉換
extension EventModel {
    init(entity: CDEventEntity) {
        self.id = entity.id
        self.title = entity.title
        self.startDate = entity.startDate
        self.endDate = entity.endDate
        self.dateType = EventDateType(rawValue: entity.dateType) ?? .single
        self.createdAt = entity.createdAt
        self.currency = entity.currency
        self.deletedAt = entity.deletedAt
        self.ownership = entity.ownership

        // Categories 按 sortOrder 排序
        self.categories = SoftDeleteOps.activeCategories(of: entity)
            .sorted { $0.sortOrder < $1.sortOrder }
            .map { CategoryModel(entity: $0) }

        self.discounts = entity.activeDiscounts
        self.bundles = entity.activeBundles
    }
}
