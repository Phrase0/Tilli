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

    @Published private(set) var report: SalesReport? {
        didSet {
            maxDailyNet = max(report?.daily.map { MoneyHelper.toChartDouble($0.net) }.max() ?? 1, 1)
            maxMonthlyNet = max(report?.monthly.map { MoneyHelper.toChartDouble($0.net) }.max() ?? 1, 1)
        }
    }
    /// 每日／每月長條的分母：報表載入時算一次（最高值至少當 1）
    private var maxDailyNet: Double = 1
    private var maxMonthlyNet: Double = 1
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

    /// 每次載入加一；背景算完時不是最新一次就丟掉結果
    private var loadGeneration = 0

    /// 當下重新計算（下拉重新整理、正在看的分頁）。時間範圍和上次不同就清掉長條與日期的選取。沒傳範圍時用「全部」。
    func loadData(timeRange: ReportTimeRange? = nil) {
        let input = prepareInput(timeRange)
        report = ReportCalculator.sales(input)
    }

    /// 在背景計算，算完才更新 `report`；期間又載入過就丟掉這次的結果。
    /// 報表頁進來時先把沒在看的分頁算好，滑過去時頁面內容不會在滑動途中被換掉。
    func loadDataInBackground(timeRange: ReportTimeRange) async {
        let input = prepareInput(timeRange)
        let generation = loadGeneration
        let result = await Task.detached(priority: .userInitiated) { ReportCalculator.sales(input) }.value
        guard generation == loadGeneration else { return }
        report = result
    }

    /// 要在背景重算前：清掉舊結果（還沒算完時顯示載入中，不顯示舊範圍的數字），並讓還在背景算的舊結果作廢
    func discardReport() {
        loadGeneration += 1
        report = nil
    }

    /// 記下範圍（和上次不同就清掉選取）、取好計算用的資料（主執行緒），並讓還在背景算的舊結果作廢
    private func prepareInput(_ timeRange: ReportTimeRange?) -> ReportInput {
        loadGeneration += 1
        let current = now()
        let range = timeRange ?? ReportTimeRange(event: dataSource.event, type: .all, now: current)
        if range != currentTimeRange {
            selectedHour = nil
            selectedDay = nil
        }
        currentTimeRange = range
        return ReportInput(
            event: dataSource.event,
            products: dataSource.products,
            categories: dataSource.categories,
            bundles: dataSource.bundles,
            transactions: dataSource.allTransactions(in: range.dateInterval(now: current)),
            voidIndex: dataSource.voidIndex,
            qrCodes: dataSource.qrCodes,
            range: range,
            now: current
        )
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

    /// 付款長條各段占整條的比例，與 `paymentGroups` 同順序（依目前選的金額或筆數）
    func paymentBarFractions() -> [Double] {
        let values = paymentGroups.map { MoneyHelper.toChartDouble(paymentMetric == .amount ? $0.amount : Decimal($0.count)) }
        let total = max(values.reduce(0, +), 0.0001)
        return values.map { $0 / total }
    }

    // MARK: - 每日／每月營收

    /// 每日長條的長度：該日實收除以範圍內最高的一天（最高值至少當 1）
    func dailyBarFraction(for row: DailyRow) -> Double {
        MoneyHelper.toChartDouble(row.net) / maxDailyNet
    }

    /// 每月長條的長度：該月實收除以範圍內最高的一個月（最高值至少當 1）
    func monthlyBarFraction(for row: MonthlyRow) -> Double {
        MoneyHelper.toChartDouble(row.net) / maxMonthlyNet
    }

    /// 有交易的日子，新的在上（折線圖下方的清單）
    var openDaysNewestFirst: [DailyRow] {
        Array((report?.daily ?? []).filter { $0.count > 0 }.reversed())
    }

    /// 有交易的天數
    var openDayCount: Int {
        (report?.daily ?? []).filter { $0.count > 0 }.count
    }

    // MARK: - 熱門時段

    /// 圖表用的時段：從最早到最晚有交易的小時，中間沒有交易的小時補 0
    var hourChartRows: [HourRow] {
        guard let hourly = report?.hourly, let first = hourly.first?.hour, let last = hourly.last?.hour else { return [] }
        return (first...last).map { hour in
            hourly.first { $0.hour == hour } ?? HourRow(hour: hour, count: 0, amount: 0)
        }
    }

    /// 熱門時段的金額是幾天的合計：範圍超過一天才有值
    var peakDaysTotal: Int? {
        guard let days = currentTimeRange?.dayCount(now: now()), days > 1 else { return nil }
        return days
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
