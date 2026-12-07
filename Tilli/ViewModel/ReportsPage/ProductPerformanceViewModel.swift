//
//  ProductPerformanceViewModel.swift
//  Tilli
//
//  商品績效頁的畫面狀態。數字全部來自 `ReportCalculator`，這裡只決定排序、占比取哪個指標與展開狀態。
//

import SwiftUI

@MainActor
final class ProductPerformanceViewModel: ObservableObject {

    @Published private(set) var report: ProductReport? {
        didSet {
            let rows = report?.products ?? []
            maxNet = max(rows.map { MoneyHelper.toChartDouble($0.net) }.max() ?? 1, 1)
            maxQuantity = max(rows.map { Double($0.quantity) }.max() ?? 1, 1)
        }
    }
    /// 排行長條的分母：報表載入時算一次（最大值至少當 1）
    private var maxNet: Double = 1
    private var maxQuantity: Double = 1
    /// 商品排行：金額或數量
    @Published var rankingMetric: ReportMetric = .amount
    /// 類別銷售：金額或數量
    @Published var categoryMetric: ReportMetric = .amount
    /// 展開中的商品／套餐列（key 由畫面決定，同一列同一個 key）
    @Published var expandedKeys: Set<String> = []

    /// 場次工作區的共用資料源
    private let dataSource: EventDataSource
    /// 範圍的「今天」基準，測試時注入
    var now: () -> Date = Date.init
    private(set) var currentTimeRange: ReportTimeRange?

    var event: EventModel { dataSource.event }

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
    }

    // MARK: - 載入

    /// 每次載入加一；背景算完時不是最新一次就丟掉結果
    private var loadGeneration = 0

    /// 當下重新計算（下拉重新整理、正在看的分頁）。沒傳範圍時用「全部」。
    func loadData(timeRange: ReportTimeRange? = nil) {
        let input = prepareInput(timeRange)
        report = ReportCalculator.products(input)
    }

    /// 在背景計算，算完才更新 `report`；期間又載入過就丟掉這次的結果。
    /// 報表頁進來時先把沒在看的分頁算好，滑過去時頁面內容不會在滑動途中被換掉。
    func loadDataInBackground(timeRange: ReportTimeRange) async {
        let input = prepareInput(timeRange)
        let generation = loadGeneration
        let result = await Task.detached(priority: .userInitiated) { ReportCalculator.products(input) }.value
        guard generation == loadGeneration else { return }
        report = result
    }

    /// 要在背景重算前：清掉舊結果（還沒算完時顯示載入中，不顯示舊範圍的數字），並讓還在背景算的舊結果作廢
    func discardReport() {
        loadGeneration += 1
        report = nil
    }

    /// 記下範圍、取好計算用的資料（主執行緒），並讓還在背景算的舊結果作廢
    private func prepareInput(_ timeRange: ReportTimeRange?) -> ReportInput {
        loadGeneration += 1
        let current = now()
        let range = timeRange ?? ReportTimeRange(event: dataSource.event, type: .all, now: current)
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

    // MARK: - 狀態

    /// 範圍內有賣出的商品；決定顯示空狀態還是內容
    var hasSalesInRange: Bool {
        !(report?.products.isEmpty ?? true)
    }

    var isExportDisabled: Bool { !hasSalesInRange }

    var totalQuantity: Int { report?.totalQuantity ?? 0 }

    // MARK: - 商品排行

    /// 依 `rankingMetric` 排序：金額（`ReportCalculator` 的順序）或數量（數量多的在前，同數量依金額）
    var rankedProducts: [ProductRow] {
        let rows = report?.products ?? []
        guard rankingMetric == .count else { return rows }
        return rows.sorted { lhs, rhs in
            if lhs.quantity != rhs.quantity { return lhs.quantity > rhs.quantity }
            return lhs.net != rhs.net ? lhs.net > rhs.net : lhs.name < rhs.name
        }
    }

    /// 與 `rankedProducts` 同順序的占比，合計 100
    func rankingPercentages() -> [Int] {
        SharePercentage.split(rankedProducts.map { rankingMetric == .amount ? $0.net : Decimal($0.quantity) })
    }

    /// 排行長條的長度：這一列的值（依 `rankingMetric`）除以所有商品中最大的值（最大值至少當 1）
    func barFraction(for row: ProductRow) -> Double {
        switch rankingMetric {
        case .amount: return MoneyHelper.toChartDouble(row.net) / maxNet
        case .count: return Double(row.quantity) / maxQuantity
        }
    }

    // MARK: - 套餐／組合

    /// 有賣出的套餐與組合（沒賣出的在「本期未售出」）
    var visibleBundles: [BundleRow] {
        (report?.bundles ?? []).filter { $0.count > 0 }
    }

    var showsBundleSection: Bool { !visibleBundles.isEmpty }

    // MARK: - 類別

    var rankedCategories: [CategoryRow] {
        let rows = report?.categories ?? []
        guard categoryMetric == .count else { return rows }
        return rows.sorted { lhs, rhs in
            if lhs.quantity != rhs.quantity { return lhs.quantity > rhs.quantity }
            return lhs.net != rhs.net ? lhs.net > rhs.net : lhs.name < rhs.name
        }
    }

    func categoryPercentages() -> [Int] {
        SharePercentage.split(rankedCategories.map { categoryMetric == .amount ? $0.net : Decimal($0.quantity) })
    }

    // MARK: - 展開

    func toggleExpansion(_ key: String) {
        if expandedKeys.contains(key) {
            expandedKeys.remove(key)
        } else {
            expandedKeys.insert(key)
        }
    }
}
