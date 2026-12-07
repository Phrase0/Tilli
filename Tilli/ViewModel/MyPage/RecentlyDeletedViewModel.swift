//
//  RecentlyDeletedViewModel.swift
//  Tilli
//
//  「最近刪除」：列出刪除未滿 30 天的場次，可復原或永久刪除。
//  編輯模式可點選多列；下方按鈕沒選時處理全部、有選時只處理選的。每個動作都先確認。
//  會員功能（目前還沒有權限檢查，所有人都能用）。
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

    /// 等待確認的動作
    enum PendingAction: Equatable {
        case restore(ids: [UUID], title: String)
        case delete(ids: [UUID], title: String)
    }

    @Published private(set) var rows: [Row] = []
    @Published private(set) var isEditing = false
    @Published private(set) var selectedIds: Set<UUID> = []
    /// 有值時顯示確認視窗
    @Published var pendingAction: PendingAction?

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
        selectedIds.formIntersection(rows.map(\.id))
        if rows.isEmpty { isEditing = false }
    }

    // MARK: - 編輯模式

    func toggleEditing() {
        isEditing.toggle()
        selectedIds.removeAll()
    }

    func toggleSelection(_ id: UUID) {
        if selectedIds.contains(id) {
            selectedIds.remove(id)
        } else {
            selectedIds.insert(id)
        }
    }

    /// 下方按鈕處理的範圍：有選就只處理選的，沒選就是全部（依清單順序）
    private var targetIds: [UUID] {
        selectedIds.isEmpty ? rows.map(\.id) : rows.map(\.id).filter(selectedIds.contains)
    }

    var hasSelection: Bool { !selectedIds.isEmpty }

    // MARK: - 確認視窗

    /// 一般模式下每列的「復原」
    func requestRestore(_ row: Row) {
        // 復原「%@」？
        pendingAction = .restore(ids: [row.id], title: String.localized("recentlyDeletedRestoreConfirmTitle \(row.title)"))
    }

    /// 下方「全部復原」／「復原」
    func requestRestoreTargets() {
        let ids = targetIds
        guard !ids.isEmpty else { return }
        let title = singleTitle(ids).map {
            // 復原「%@」？
            String.localized("recentlyDeletedRestoreConfirmTitle \($0)")
        } ?? String.localized("recentlyDeletedRestoreManyTitle \(ids.count)") // 復原 %lld 個場次？
        pendingAction = .restore(ids: ids, title: title)
    }

    /// 下方「全部刪除」／「刪除」
    func requestDeleteTargets() {
        let ids = targetIds
        guard !ids.isEmpty else { return }
        let title = singleTitle(ids).map {
            // 永久刪除「%@」？
            String.localized("recentlyDeletedDeleteConfirmTitle \($0)")
        } ?? String.localized("recentlyDeletedDeleteManyTitle \(ids.count)") // 永久刪除 %lld 個場次？
        pendingAction = .delete(ids: ids, title: title)
    }

    /// 只有一個場次時回傳它的名稱（確認視窗標題用名稱，多個用數量）
    private func singleTitle(_ ids: [UUID]) -> String? {
        guard ids.count == 1 else { return nil }
        return rows.first { $0.id == ids[0] }?.title
    }

    /// 執行確認過的動作；永久刪除在背景做，做完才重新載入清單。
    /// 動作由呼叫端在按下確認的當下傳進來：確認視窗關閉時會清空 `pendingAction`，
    /// 排到稍後執行的工作不能再回頭讀它。
    @MainActor
    func confirm(_ action: PendingAction, using repository: EventRepository, now: Date = Date()) async {
        pendingAction = nil
        switch action {
        case let .restore(ids, _):
            _ = repository.restoreEvents(ids)
        case let .delete(ids, _):
            _ = await repository.permanentlyDeleteEvents(ids, now: now)
        }
        selectedIds.removeAll()
        load(using: repository, now: now)
    }
}
