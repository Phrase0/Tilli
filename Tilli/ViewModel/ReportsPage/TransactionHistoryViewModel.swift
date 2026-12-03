//
//  TransactionViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/9/4.
//

import SwiftUI
import Foundation

// MARK: - 排序類型

enum TransactionSortType {
    case time    // 按時間（保留日期分組）
    case amount  // 按金額（打平列表）
}

// MARK: - 篩選

/// 交易明細的篩選：全部、現金、電子支付、單一收款碼（按收款碼 id，改名前後是同一個）、已作廢
enum TransactionFilter: Hashable {
    case all
    case cash
    case ePayment
    case qrCode(UUID)
    case voided
}

@MainActor
class TransactionHistoryViewModel: ObservableObject {

    /// 場次工作區的共用資料源
    private let dataSource: EventDataSource

    var event: EventModel { dataSource.event }

    // Transaction History 相關狀態
    @Published var transactions: [TransactionModel] = [] {
        didSet { memo = Memo() }
    }
    @Published var groupedTransactions: [DailyTransactionGroup] = []
    @Published var expandedDailyGroupIds: Set<Date> = []  // 日期分組展開狀態

    // 排序狀態
    @Published var sortType: TransactionSortType = .time
    @Published var sortAscending: Bool = false {  // false = 降序（新→舊 / 高→低）
        didSet {
            memo = Memo()
            expandedDailyGroupIds = defaultExpandedDates()
        }
    }

    // 篩選狀態
    @Published var filter: TransactionFilter = .all {
        didSet {
            memo = Memo()
            expandedDailyGroupIds = defaultExpandedDates()
        }
    }

    /// 畫面每次重畫都會讀下面幾個衍生清單（上千筆時排序、分組、掃描都要幾十毫秒），
    /// 所以算一次就存起來，交易、篩選、排序方向變了才清掉。
    private struct Memo {
        var filtered: [TransactionModel]?
        var sortedFlat: [TransactionModel]?
        var grouped: [DailyTransactionGroup]?
        var options: [(filter: TransactionFilter, title: String)]?
    }
    private var memo = Memo()

    // MARK: - 篩選後的交易（用於金額排序的打平列表）

    /// 篩選後的交易列表。除了「已作廢」，其他篩選仍列出作廢交易（卡片變淡）。
    var filteredTransactions: [TransactionModel] {
        if let cached = memo.filtered { return cached }
        let result = computeFilteredTransactions()
        memo.filtered = result
        return result
    }

    private func computeFilteredTransactions() -> [TransactionModel] {
        switch filter {
        case .all:
            return transactions
        case .cash:
            return transactions.filter { $0.paymentMethod == .cash }
        case .ePayment:
            return transactions.filter { $0.paymentMethod == .ePayment }
        case .qrCode(let id):
            return transactions.filter { $0.paymentQRCodeId == id }
        case .voided:
            return transactions.filter { isVoided($0) }
        }
    }

    /// 篩選選單的選項：全部、現金、電子支付、本場次出現過的各收款碼、已作廢。
    /// 收款碼依 id 合併，名稱用目前的（找不到用最近一筆交易記下的名稱）。
    var filterOptions: [(filter: TransactionFilter, title: String)] {
        if let cached = memo.options { return cached }
        let result = computeFilterOptions()
        memo.options = result
        return result
    }

    private func computeFilterOptions() -> [(filter: TransactionFilter, title: String)] {
        var options: [(filter: TransactionFilter, title: String)] = [
            (.all, String.localized("transactionFilterAll")),
            (.cash, String.localized("transactionFilterCash")),
            (.ePayment, String.localized("transactionFilterEPayment"))
        ]
        let used = dataSource.allTransactions.filter { $0.paymentQRCodeId != nil }
        let usedIds = Set(used.compactMap(\.paymentQRCodeId))
        let ordered = dataSource.qrCodes.map(\.id).filter { usedIds.contains($0) }
            + usedIds.filter { id in !dataSource.qrCodes.contains { $0.id == id } }.sorted { $0.uuidString < $1.uuidString }
        for id in ordered {
            let snapshot = used.filter { $0.paymentQRCodeId == id }
                .max { $0.displayDate < $1.displayDate }?.paymentQRCodeName
            let title = dataSource.qrCodeName(for: id) ?? snapshot ?? String.localized("reportQRCodeUnrecorded")
            options.append((.qrCode(id), title))
        }
        options.append((.voided, String.localized("transactionFilterVoided")))
        return options
    }

    /// 目前篩選的名稱（顯示在篩選按鈕上）
    var filterTitle: String {
        filterOptions.first { $0.filter == filter }?.title ?? String.localized("transactionFilterAll")
    }

    /// 金額排序時使用的打平列表
    var sortedFlatTransactions: [TransactionModel] {
        if let cached = memo.sortedFlat { return cached }
        let filtered = filteredTransactions
        let result = sortAscending
            ? filtered.sorted { $0.totalAmount < $1.totalAmount }
            : filtered.sorted { $0.totalAmount > $1.totalAmount }
        memo.sortedFlat = result
        return result
    }

    /// 時間排序時使用的分組列表（已套用篩選）
    var filteredGroupedTransactions: [DailyTransactionGroup] {
        if let cached = memo.grouped { return cached }
        let result = computeFilteredGroups()
        memo.grouped = result
        return result
    }

    private func computeFilteredGroups() -> [DailyTransactionGroup] {
        let calendar = Calendar.current
        let filtered = filteredTransactions

        // 按 displayDate 分組
        let grouped = Dictionary(grouping: filtered) { transaction in
            calendar.startOfDay(for: transaction.displayDate)
        }

        // 轉換為 DailyTransactionGroup
        let groups = grouped.map { date, txs in
            DailyTransactionGroup(
                date: date,
                effectiveTransactions: dataSource.voidIndex.effective(txs),
                transactions: sortAscending
                    ? txs.sorted { $0.displayDate < $1.displayDate }
                    : txs.sorted { $0.displayDate > $1.displayDate }
            )
        }

        // 按日期排序
        return sortAscending
            ? groups.sorted { $0.date < $1.date }
            : groups.sorted { $0.date > $1.date }
    }

    /// 是否為作廢交易（經場次共用的作廢索引）
    func isVoided(_ transaction: TransactionModel) -> Bool {
        dataSource.voidIndex.isVoided(transaction.id)
    }

    /// 是否有套用篩選（用於顯示篩選狀態）
    var hasActiveFilter: Bool {
        return filter != .all
    }

    // MARK: - 日期標題與卡片文字

    /// 日期標題的金額：篩選「已作廢」時是作廢金額，其他是有效交易的合計
    func headerAmount(for group: DailyTransactionGroup) -> Decimal {
        filter == .voided ? group.voidedAmount : group.totalAmount
    }

    /// 日期標題的筆數文字：篩選「已作廢」時是「作廢 N 筆」，其他是「N 筆交易」
    func headerCountText(for group: DailyTransactionGroup) -> String {
        filter == .voided
            ? String.localized("transactionDailyVoidedCount \(group.voidedCount)")
            : String.localized("transactionDailyCount \(group.count)")
    }

    /// 卡片的付款標籤：現金寫「現金」，電子支付寫交易當下記下的收款碼名稱（沒有就寫「電子支付」）
    func paymentLabel(for transaction: TransactionModel) -> String {
        guard transaction.paymentMethod == .ePayment else { return transaction.paymentMethod.displayName }
        if let name = transaction.paymentQRCodeName, !name.isEmpty { return name }
        return transaction.paymentMethod.displayName
    }

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
    }

    // MARK: - 排序切換

    /// 切換排序類型或方向
    func toggleSort(_ type: TransactionSortType) {
        if sortType == type {
            // 同一個：切換方向
            sortAscending.toggle()
        } else {
            // 不同：切換類型，重置為降序
            sortType = type
            sortAscending = false
        }
    }

    // MARK: - Transaction History 相關方法

    /// 載入交易資料（支援時間範圍）
    func loadData(timeRange: ReportTimeRange? = nil) {
        // 共用資料源，切換 timeRange 只在記憶體篩選，不查 DB
        transactions = dataSource.allTransactions(in: timeRange?.dateInterval)

        // 按日分組交易
        groupTransactionsByDate()
    }
    
    /// 將交易按日期分組（使用 displayDate 進行分組）
    private func groupTransactionsByDate() {
        let calendar = Calendar.current

        // 按 displayDate 分組（優先使用 occurredAt，否則用 timestamp）
        let grouped = Dictionary(grouping: transactions) { transaction in
            calendar.startOfDay(for: transaction.displayDate)
        }

        // 轉換為 DailyTransactionGroup 並排序
        groupedTransactions = grouped.map { date, txs in
            DailyTransactionGroup(
                date: date,
                effectiveTransactions: dataSource.voidIndex.effective(txs),
                transactions: txs.sorted { $0.displayDate > $1.displayDate }
            )
        }.sorted { $0.date > $1.date }

        initializeDailyGroupExpansion()
    }
    
    /// 預設只展開畫面上排第一的那一天（時間排序的日期區塊不是 LazyVStack，全部展開會一次建出上千張卡片，
    /// 進頁面與每次重畫都很慢）；其他日期收合，點日期標題展開。依目前的篩選與排序方向決定是哪一天。
    private func defaultExpandedDates() -> Set<Date> {
        Set(filteredGroupedTransactions.prefix(1).map(\.date))
    }

    /// 重新載入後：使用者展開過而且還存在的日期維持展開；沒有就用預設
    private func initializeDailyGroupExpansion() {
        let existing = Set(groupedTransactions.map(\.date))
        let kept = expandedDailyGroupIds.intersection(existing)
        expandedDailyGroupIds = kept.isEmpty ? defaultExpandedDates() : kept
    }

    // MARK: - 交易明細

    /// 明細頁與卡片共用的還原結果（只讀交易快照）
    func breakdown(for transaction: TransactionModel) -> TransactionBreakdown {
        TransactionBreakdown(transaction: transaction)
    }

    /// 卡片「共 N 項商品」：套餐算 1 項、同一商品的拆列算 1 項
    func itemCount(for transaction: TransactionModel) -> Int {
        breakdown(for: transaction).itemCount
    }

    // MARK: - 日期分組展開/收合
    
    /// 切換日期分組的展開/收合狀態
    /// 展開／收合不加動畫（動畫會讓列表跳動）
    func toggleDailyGroupExpansion(_ date: Date) {
        if expandedDailyGroupIds.contains(date) {
            expandedDailyGroupIds.remove(date)
        } else {
            expandedDailyGroupIds.insert(date)
        }
    }
    
    /// 檢查日期分組是否展開
    func isDailyGroupExpanded(_ date: Date) -> Bool {
        return expandedDailyGroupIds.contains(date)
    }
    
    func formatAmount(_ amount: Decimal, currency: String? = nil) -> String {
        let currencyCode = currency ?? event.currency
        return MoneyHelper.format(amount, currencyCode: currencyCode)
    }

    func paymentMethodColor(_ method: PaymentMethod) -> Color {
        switch method {
        case .cash:
            return .pink
        case .ePayment:
            return .purple
        }
    }
}

// MARK: - 資料模型

/// 每日交易分組
struct DailyTransactionGroup: Identifiable {
    let id = UUID()
    let date: Date
    /// 當日有效交易（由 `TransactionVoidIndex.effective` 算好傳入，統計只看這份）
    let effectiveTransactions: [TransactionModel]
    /// 當日所有交易（含作廢，列表要顯示）
    let transactions: [TransactionModel]

    /// 當日總金額（只算有效交易）
    var totalAmount: Decimal {
        effectiveTransactions.reduce(0) { MoneyHelper.add($0, $1.totalAmount) }
    }

    /// 當日交易筆數（只算有效交易）
    var count: Int {
        effectiveTransactions.count
    }

    /// 當日作廢的交易
    var voidedTransactions: [TransactionModel] {
        let effectiveIds = Set(effectiveTransactions.map(\.id))
        return transactions.filter { !effectiveIds.contains($0.id) }
    }

    var voidedCount: Int { voidedTransactions.count }

    /// 當日作廢交易的金額合計
    var voidedAmount: Decimal {
        voidedTransactions.reduce(0) { MoneyHelper.add($0, $1.totalAmount) }
    }
    
    /// 日期顯示文字
    var dateText: String {
        DateFormatter.dateWithWeekday.string(from: date)
    }
}
