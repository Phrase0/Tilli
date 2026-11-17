//
//  RecentlyDeletedViewModel.swift
//  Tilli
//
//  「最近刪除」：列出刪除未滿 30 天的場次並復原。會員功能，權限檢查於第 4 批加入。
//

import SwiftUI

final class RecentlyDeletedViewModel: ObservableObject {

    struct Row: Identifiable {
        let id: UUID
        let title: String
        let dateText: String
        let deletedAtText: String
        let daysLeft: Int
    }

    @Published private(set) var rows: [Row] = []
    /// 等待確認復原的場次；有值時顯示確認視窗
    @Published var pendingRestore: Row?

    func load(using repository: EventRepository, now: Date = Date()) {
        rows = repository.fetchRecentlyDeletedEvents(now: now).map { event in
            Row(
                id: event.id,
                title: event.title,
                dateText: event.displayDateRange,
                deletedAtText: DateFormatter.dateTime.string(from: event.deletedAt ?? now),
                daysLeft: RecentlyDeleted.daysRemaining(deletedAt: event.deletedAt ?? now, now: now)
            )
        }
    }

    /// 按「復原」：先跳確認視窗，確認後才復原
    func requestRestore(_ row: Row) {
        pendingRestore = row
    }

    func confirmRestore(using repository: EventRepository, now: Date = Date()) {
        guard let row = pendingRestore else { return }
        pendingRestore = nil
        _ = repository.restoreEvent(row.id, now: now)
        load(using: repository, now: now)
    }
}
