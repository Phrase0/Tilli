//
//  InventoryChangeHistory.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  商品詳細頁的異動紀錄（值型別，只有 `InventoryProductDetailViewModel` 用）：
//  時間範圍內的異動依日分組；同一天的「銷售出庫」合成一列（點開看單筆），其他異動逐筆列出。
//  天與列都是新到舊；銷售列的位置用當天最後一筆銷售的時間。
//

import Foundation

/// 一天的異動
struct InventoryChangeDay: Identifiable, Equatable {
    /// 當天 00:00
    let id: Date
    let entries: [InventoryChangeEntry]
}

/// 一天裡的一列：合併的銷售，或一筆其他異動
enum InventoryChangeEntry: Identifiable, Equatable {
    case sales(InventorySalesSummary)
    case change(InventoryChangeModel)

    var id: String {
        switch self {
        case .sales(let summary): return "sales-\(summary.day.timeIntervalSince1970)"
        case .change(let change): return change.id.uuidString
        }
    }

    /// 排序用的時間（銷售列為當天最後一筆）
    var latest: Date {
        switch self {
        case .sales(let summary): return summary.last
        case .change(let change): return change.timestamp
        }
    }
}

/// 一天的銷售出庫合計
struct InventorySalesSummary: Equatable {
    /// 當天 00:00
    let day: Date
    /// 變化量合計（負數）
    let total: Int
    /// 筆數
    let count: Int
    let first: Date
    let last: Date
    /// 單筆明細，新到舊
    let changes: [InventoryChangeModel]
}

enum InventoryChangeHistory {
    /// 範圍內（半開區間）的異動依日分組
    static func days(_ changes: [InventoryChangeModel], in interval: DateInterval, calendar: Calendar) -> [InventoryChangeDay] {
        let inRange = changes.filter { interval.containsHalfOpen($0.timestamp) }
        let byDay = Dictionary(grouping: inRange) { calendar.startOfDay(for: $0.timestamp) }

        return byDay.keys.sorted(by: >).map { day in
            let dayChanges = byDay[day] ?? []
            let sales = dayChanges.filter { $0.reason == .salesOut }.sorted { $0.timestamp > $1.timestamp }
            var entries = dayChanges.filter { $0.reason != .salesOut }.map(InventoryChangeEntry.change)
            if let last = sales.first, let first = sales.last {
                entries.append(.sales(InventorySalesSummary(
                    day: day,
                    total: sales.reduce(0) { $0 + $1.change },
                    count: sales.count,
                    first: first.timestamp,
                    last: last.timestamp,
                    changes: sales
                )))
            }
            return InventoryChangeDay(id: day, entries: entries.sorted { $0.latest > $1.latest })
        }
    }
}
