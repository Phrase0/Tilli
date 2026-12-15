//
//  InventoryChangeHistory.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  商品詳細頁的異動紀錄（值型別，只有 `InventoryProductDetailViewModel` 用）：
//  不分時間範圍，全部異動依日分組；同一天、同一個原因合成一組（只有一筆也是一組，點開看單筆）。
//  「其他調整」不論自訂原因都在同一組，自訂原因在單筆顯示。
//  天、組、單筆都是新到舊；組的位置用組內最後一筆的時間。
//

import Foundation

/// 一天的異動
struct InventoryChangeDay: Identifiable, Equatable {
    /// 當天 00:00
    let id: Date
    let groups: [InventoryChangeGroup]
}

/// 一天裡同一個原因的異動
struct InventoryChangeGroup: Identifiable, Equatable {
    /// 當天 00:00
    let day: Date
    let reason: InventoryChangeReason
    /// 變化量合計
    let total: Int
    /// 筆數
    let count: Int
    let first: Date
    let last: Date
    /// 單筆明細，新到舊
    let changes: [InventoryChangeModel]

    var id: String { "\(day.timeIntervalSince1970)-\(reason.rawValue)" }
}

enum InventoryChangeHistory {
    /// 全部異動依日、依原因分組
    static func days(_ changes: [InventoryChangeModel], calendar: Calendar) -> [InventoryChangeDay] {
        let byDay = Dictionary(grouping: changes) { calendar.startOfDay(for: $0.timestamp) }

        return byDay.keys.sorted(by: >).map { day in
            let byReason = Dictionary(grouping: byDay[day] ?? [], by: \.reason)
            let groups = byReason.compactMap { reason, list -> InventoryChangeGroup? in
                let sorted = list.sorted { $0.timestamp > $1.timestamp }
                guard let last = sorted.first, let first = sorted.last else { return nil }
                return InventoryChangeGroup(
                    day: day,
                    reason: reason,
                    total: sorted.reduce(0) { $0 + $1.change },
                    count: sorted.count,
                    first: first.timestamp,
                    last: last.timestamp,
                    changes: sorted
                )
            }
            return InventoryChangeDay(id: day, groups: groups.sorted {
                $0.last != $1.last ? $0.last > $1.last : $0.reason.rawValue < $1.reason.rawValue
            })
        }
    }
}
