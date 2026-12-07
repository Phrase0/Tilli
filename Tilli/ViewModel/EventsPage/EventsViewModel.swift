//
//  EventsViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/4/23.
//

import SwiftUI
import Combine

/// 場次卡片上的有效交易筆數與金額（作廢的交易不算）
struct EventSummary: Equatable {
    let count: Int
    let total: Decimal

    static let empty = EventSummary(count: 0, total: 0)
}

/// 場次列表的一個區塊：同一個狀態的場次（今天｜即將到來｜已結束）
struct EventStatusSection: Identifiable, Equatable {
    let status: EventStatus
    let events: [EventModel]

    var id: EventStatus { status }
}

/// 場次頁（列表與月曆兩種模式）的 ViewModel。
///
/// 畫面只讀這裡的 `events`、`summary(for:)`；資料在 `load()` 一次從 Repository 讀好，
/// 頁面出現時、每次寫入場次後、匯入寫入後（`localDataDidChange`）各讀一次，別的 Repository 改過的場次資料也會跟著更新。
class EventsViewModel: ObservableObject {
    @Published var displayMode: EventsDisplayMode = .list
    /// 列表的搜尋文字（比對場次名稱）
    @Published var searchText = ""

    /// 未刪除的場次（Repository 讀出的順序）
    @Published private(set) var events: [EventModel] = []
    @Published private(set) var summaries: [UUID: EventSummary] = [:]
    /// 場次設定頁正在編輯的場次的類別（`startEditing` 時讀一次，表單開著時不再查）
    @Published private(set) var editingCategories: [CategoryModel] = []

    // MARK: - 批次選取相關狀態
    @Published var isSelectionMode = false
    @Published var selectedEventIds: Set<UUID> = []

    private var eventRepository: EventRepository?
    private var transactionDataManager: TransactionRepository?
    private var productRepository: ProductRepository?
    private var qrCodeRepository: QRCodeRepository?
    private let defaults: UserDefaults
    /// 場次狀態用的「現在」，測試時注入
    var now: () -> Date = Date.init

    /// 匯入寫入後重新載入：匯入畫面蓋在場次頁上時不會觸發 onAppear（跟著這個物件釋放而取消）
    private var localDataObserver: AnyCancellable?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.load() }
    }

    func updateDataManagers(
        eventRepository: EventRepository,
        transactionDataManager: TransactionRepository,
        productRepository: ProductRepository,
        qrCodeRepository: QRCodeRepository
    ) {
        self.eventRepository = eventRepository
        self.transactionDataManager = transactionDataManager
        self.productRepository = productRepository
        self.qrCodeRepository = qrCodeRepository
    }

    /// 匯出場次時可勾選的收款碼（未刪除，依排序）
    var exportableQRCodes: [QRCodeModel] {
        qrCodeRepository?.qrCodes ?? []
    }

    /// 從 Repository 重新讀場次，並一次算好所有場次的有效交易筆數與金額
    func load() {
        guard let eventRepository, let transactionDataManager else { return }
        eventRepository.fetchEvents()
        events = eventRepository.events
        let effective = transactionDataManager.effectiveSummaries(forEventIds: events.map(\.id))
        summaries = effective.mapValues { EventSummary(count: $0.count, total: $0.total) }
    }

    /// 場次卡片顯示的交易摘要（只讀 `load()` 算好的結果）
    func summary(for event: EventModel) -> EventSummary {
        summaries[event.id] ?? .empty
    }

    /// 依場次目前的狀態，決定進入工作區時預設停在哪個分頁。
    ///
    /// 場次尚未有任何商品時，不論狀態為何一律先進「管理商品」（沒東西可收銀、沒東西可分析）；
    /// 否則依場次狀態：尚未開始 → 管理商品，進行中 → 開始收銀，已結束 → 查看分析。
    func defaultWorkspaceTab(for event: EventModel) -> WorkspaceTab {
        let hasProducts = productRepository
            .map { !$0.fetchProducts(forEventId: event.id).isEmpty } ?? false
        guard hasProducts else { return .inventory }

        switch event.status(now: now()) {
        case .upcoming:  return .inventory
        case .ongoing:   return .pos
        case .completed: return .reports
        }
    }

    /// 列表顯示的場次：套用搜尋，依狀態（今天、即將到來、已結束）再依開始日期新到舊排序
    var displayedEvents: [EventModel] {
        sortedFilteredEvents(by: searchText, from: events)
    }

    /// 列表的區塊：依「今天、即將到來、已結束」的順序，沒有場次的狀態不列
    var statusSections: [EventStatusSection] {
        let now = now()
        let displayed = displayedEvents
        return [EventStatus.ongoing, .upcoming, .completed].compactMap { status in
            let events = displayed.filter { $0.status(now: now) == status }
            return events.isEmpty ? nil : EventStatusSection(status: status, events: events)
        }
    }

    func sortedFilteredEvents(by keyword: String, from events: [EventModel]) -> [EventModel] {
        let filtered = filteredEvents(by: keyword, from: events)

        let now = now()
        return filtered.sorted {
            switch ($0.status(now: now), $1.status(now: now)) {
            case (.ongoing, _): return true
            case (_, .ongoing): return false
            case (.upcoming, .completed): return true
            case (.completed, .upcoming): return false
            default:
                return $0.startDate > $1.startDate
            }
        }
    }

    func filteredEvents(by keyword: String, from events: [EventModel]) -> [EventModel] {
        if keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return events
        } else {
            return events.filter {
                $0.title.localizedCaseInsensitiveContains(keyword)
            }
        }
    }

    func addEvent(_ newEvent: EventModel, categories: [CategoryModel]) {
        _ = eventRepository?.addEvent(newEvent, categories: categories)
        load()
    }

    func updateEvent(_ updatedEvent: EventModel, categories: [CategoryModel]) {
        _ = eventRepository?.updateEvent(updatedEvent, categories: categories)
        load()
    }

    /// 開啟場次設定頁前呼叫：讀一次場次目前未刪除的類別（依 sortOrder）存進 `editingCategories`
    func startEditing(_ event: EventModel) {
        editingCategories = eventRepository?.fetchCategories(forEventId: event.id) ?? []
    }

    func deleteEvent(_ event: EventModel) {
        _ = eventRepository?.deleteEvent(event.id)
        load()
    }

    // MARK: - 擁有者（不是擁有者時只能收銀、作廢、排序、匯出、刪自己的副本）

    /// 刪除別台的場次時，上次匯出或匯入之後才收的交易筆數（還沒傳回擁有者）
    func unsentTransactionCount(for event: EventModel) -> Int {
        guard !event.isOwnedByThisDevice, let transactionDataManager else { return 0 }
        let since = SharedEventRegistry.lastSharedAt(event.id, defaults: defaults) ?? .distantPast
        return transactionDataManager.fetchTransactions(forEventId: event.id).filter { $0.timestamp > since }.count
    }

    /// 刪除確認視窗的內文；別台的場次有還沒傳回的交易時多一行
    func deleteMessage(for event: EventModel) -> String {
        // 刪除後可在「最近刪除」復原…
        let message = String.localized("eventsDeleteConfirmMessage")
        let unsent = unsentTransactionCount(for: event)
        guard unsent > 0 else { return message }
        // 有 %1$lld 筆交易還沒傳回 %2$@。
        return message + "\n" + String.localized("ownershipUnsentTransactions \(unsent) \(event.ownership.deviceName ?? "")")
    }

    // MARK: - 批次選取 UI 邏輯

    func enterSelectionMode() {
        isSelectionMode = true
        selectedEventIds.removeAll()
    }

    func exitSelectionMode() {
        isSelectionMode = false
        selectedEventIds.removeAll()
    }

    func toggleSelection(eventId: UUID) {
        if selectedEventIds.contains(eventId) {
            selectedEventIds.remove(eventId)
        } else {
            selectedEventIds.insert(eventId)
        }
    }

    func selectAll(events: [EventModel]) {
        selectedEventIds = Set(events.map { $0.id })
    }

    func deselectAll() {
        selectedEventIds.removeAll()
    }

    func isAllSelected(events: [EventModel]) -> Bool {
        guard !events.isEmpty else { return false }
        return events.allSatisfy { selectedEventIds.contains($0.id) }
    }

    var selectedCount: Int {
        selectedEventIds.count
    }

    var isDeleteButtonDisabled: Bool {
        selectedEventIds.isEmpty
    }

    /// 刪除選取的場次：同一次存檔，存檔失敗時一個都不刪
    func deleteSelectedEvents() {
        _ = eventRepository?.deleteEvents(Array(selectedEventIds))
        exitSelectionMode()
        load()
    }
}
