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
    @Published var transactions: [TransactionModel] = []
    @Published var groupedTransactions: [DailyTransactionGroup] = []
    @Published var expandedDailyGroupIds: Set<Date> = []  // 日期分組展開狀態
    @Published var currentTimeRange: ReportTimeRange?

    // 排序狀態
    @Published var sortType: TransactionSortType = .time
    @Published var sortAscending: Bool = false  // false = 降序（新→舊 / 高→低）

    // 篩選狀態
    @Published var filter: TransactionFilter = .all

    // MARK: - 篩選後的交易（用於金額排序的打平列表）

    /// 篩選後的交易列表。除了「已作廢」，其他篩選仍列出作廢交易（卡片變淡）。
    var filteredTransactions: [TransactionModel] {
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
        let filtered = filteredTransactions
        if sortAscending {
            return filtered.sorted { $0.totalAmount < $1.totalAmount }
        } else {
            return filtered.sorted { $0.totalAmount > $1.totalAmount }
        }
    }

    /// 時間排序時使用的分組列表（已套用篩選）
    var filteredGroupedTransactions: [DailyTransactionGroup] {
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
        // 儲存當前時間範圍（用於 CSV 匯出）
        self.currentTimeRange = timeRange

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

        // 初始化所有日期為展開狀態
        initializeDailyGroupExpansion()
    }
    
    private func initializeDailyGroupExpansion() {
        expandedDailyGroupIds = Set(groupedTransactions.map { $0.date })
    }
    
    func generateCSVContent() -> String {
        let currencyCode = event.currency
        let currency = Currency(rawValue: currencyCode) ?? .twd
        var csvContent = ""

        // 交易明細
        let csvTitle = String.localized("csvTransactionTitle")
        if let timeRange = currentTimeRange {
            csvContent += "\(csvTitle)_\(event.title), \(timeRange.csvDateRangeText)\n"
        } else {
            csvContent += "\(csvTitle)_\(event.title)\n"
        }
        csvContent += "\n"

        // 交易編號,日期時間,支付方式,商品名稱,類別,單價,數量,小計,整單折扣,總金額,是否補登
        let h1 = String.localized("csvTransactionId")
        let h2 = String.localized("csvDateTime")
        let h3 = String.localized("csvPaymentMethod")
        let h4 = String.localized("csvProductName")
        let h5 = String.localized("csvCategory")
        let h6 = String.localized("csvUnitPrice \(currencyCode)")
        let h7 = String.localized("csvQuantity")
        let h8 = String.localized("csvSubtotal \(currencyCode)")
        let h9 = String.localized("csvOrderDiscount")
        let h10 = String.localized("csvTotalAmount \(currencyCode)")
        let h11 = String.localized("csvBackdated")
        csvContent += "\(h1),\(h2),\(h3),\(h4),\(h5),\(h6),\(h7),\(h8),\(h9),\(h10),\(h11)\n"

        for transaction in dataSource.voidIndex.effective(transactions).sorted(by: { $0.displayDate > $1.displayDate }) {
            let transactionId = transaction.displayNumber
            let dateTime = DateFormatter.dateTime.string(from: transaction.displayDate)
            let paymentMethod = transaction.paymentMethod.displayName
            let totalAmount = MoneyHelper.toDisplayString(transaction.totalAmount, currency: currency)

            let transactionDiscount = DiscountCalculator.deductionText(for: transaction) ?? "-"

            for item in transaction.items {
                let productName = CSVExporter.escape(item.name)
                let category = CSVExporter.escape(item.category)
                let unitPrice = MoneyHelper.toDisplayString(item.price, currency: currency)
                let quantity = "\(item.quantity)"
                let subtotal = MoneyHelper.toDisplayString(item.total, currency: currency)
                // 是
                let isBackdated = transaction.isBackdated ? String.localized("csvYes") : "-"

                let row = "\(transactionId),\(dateTime),\(paymentMethod),\(productName),\(category),\(unitPrice),\(quantity),\(subtotal),\(transactionDiscount),\(totalAmount),\(isBackdated)\n"
                csvContent += row
            }
        }

        return csvContent
    }

    func createTempCSVFileURL() -> URL {
        // 交易明細
        return CSVExporter.write(
            content: generateCSVContent(),
            label: String.localized("csvFileTransactionDetail"),
            eventTitle: event.title
        )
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
