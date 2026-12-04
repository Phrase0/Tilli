//
//  SalesAnalyticsViewModel.swift
//  Tilli
//
//  銷售分析頁的畫面狀態。數字全部來自 `ReportCalculator`，這裡不做任何累加。
//

import SwiftUI

/// 付款方式的一組：現金，或電子支付（含依收款碼拆開的子列）
struct PaymentGroup: Identifiable, Equatable {
    let method: PaymentMethod
    let count: Int
    let amount: Decimal
    /// 電子支付依收款碼拆開的列；現金為空
    let rows: [PaymentRow]

    var id: String { method.rawValue }
}

@MainActor
final class SalesAnalyticsViewModel: ObservableObject {

    enum TrendMode {
        case daily
        case monthly
    }

    @Published private(set) var report: SalesReport?
    @Published var paymentMetric: ReportMetric = .amount
    @Published var selectedHour: Int?
    @Published var selectedDay: Date?
    @Published var trendMode: TrendMode = .daily

    /// 場次工作區的共用資料源
    private let dataSource: EventDataSource
    private(set) var currentTimeRange: ReportTimeRange?
    /// 範圍的「今天」基準，測試時注入
    var now: () -> Date = Date.init

    var event: EventModel { dataSource.event }

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
    }

    // MARK: - 載入

    /// 重新計算。時間範圍和上次不同就清掉長條與日期的選取。沒傳範圍時用「全部」。
    func loadData(timeRange: ReportTimeRange? = nil) {
        let now = now()
        let range = timeRange ?? ReportTimeRange(event: dataSource.event, type: .all, now: now)
        if range != currentTimeRange {
            selectedHour = nil
            selectedDay = nil
        }
        currentTimeRange = range
        report = ReportCalculator.sales(ReportInput(
            event: dataSource.event,
            products: dataSource.products,
            categories: dataSource.categories,
            bundles: dataSource.bundles,
            transactions: dataSource.allTransactions(in: range.dateInterval(now: now)),
            voidIndex: dataSource.voidIndex,
            qrCodes: dataSource.qrCodes,
            range: range,
            now: now
        ))
    }

    // MARK: - 顯示規則

    /// 多日、永久場次且範圍超過一天才有每日營收
    var showsDailyRevenue: Bool {
        event.dateType != .single && (currentTimeRange?.dayCount(now: now()) ?? 1) > 1
    }

    /// 範圍超過 60 天才有每日／每月切換
    var showsMonthToggle: Bool {
        currentTimeRange?.exceedsSixtyDays(now: now()) == true
    }

    var isMonthly: Bool {
        showsMonthToggle && trendMode == .monthly
    }

    /// 範圍內沒有交易也沒有作廢
    var isEmpty: Bool {
        guard let report else { return true }
        return report.count == 0 && report.voidCount == 0
    }

    var isExportDisabled: Bool { isEmpty }

    // MARK: - 付款方式

    var paymentGroups: [PaymentGroup] {
        guard let report else { return [] }
        return [PaymentMethod.cash, .ePayment].compactMap { method in
            let rows = report.payments.filter { $0.method == method }
            guard !rows.isEmpty else { return nil }
            return PaymentGroup(
                method: method,
                count: rows.reduce(0) { $0 + $1.count },
                amount: MoneyHelper.sum(rows.map(\.amount)),
                rows: method == .ePayment ? rows : []
            )
        }
    }

    /// 各組占比，依目前選的金額或筆數，合計 100
    func paymentPercentages() -> [Int] {
        SharePercentage.split(paymentGroups.map { paymentMetric == .amount ? $0.amount : Decimal($0.count) })
    }

    // MARK: - 選取

    /// 點折線圖的點或清單的日期：選取那一天，再點一次取消
    func selectDay(_ day: Date) {
        selectedDay = selectedDay == day ? nil : day
    }

    /// 點長條或清單的時段：選取那個小時，再點一次取消
    func selectHour(_ hour: Int) {
        selectedHour = selectedHour == hour ? nil : hour
    }
}
