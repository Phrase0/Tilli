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

    func restore(_ eventId: UUID, using repository: EventRepository, now: Date = Date()) {
        _ = repository.restoreEvent(eventId, now: now)
        load(using: repository, now: now)
    }
}
