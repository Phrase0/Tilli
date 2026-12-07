//
//  ReportsViewModel.swift
//  Tilli
//
//  Created by Peiyun.
//

import SwiftUI
import Combine

enum ReportsTab: Int, CaseIterable {
    case transactions = 0
    case performance = 1
    case analytics = 2
}

@MainActor
class ReportsViewModel: ObservableObject {

    /// 場次工作區的共用資料源
    private let dataSource: EventDataSource
    /// 範圍的「今天」基準，測試時注入
    var now: () -> Date = Date.init
    /// 上次計算用的時間範圍：還沒進過報表頁時為 nil（匯入後不算）
    private var currentTimeRange: ReportTimeRange?
    /// 匯入後資料源重新載入時，停在報表頁也重算（跟著這個物件釋放而取消）
    private var importObserver: AnyCancellable?

    /// 目前選的時間範圍。換類型一律重算；自訂起訖日變動只在類型是「自訂」時重算。
    @Published var timeRange: ReportTimeRange {
        didSet {
            let typeChanged = timeRange.type != oldValue.type
            let customDatesChanged = timeRange.customStart != oldValue.customStart || timeRange.customEnd != oldValue.customEnd
            if typeChanged || (timeRange.type == .custom && customDatesChanged) {
                loadAllData()
            }
        }
    }
    /// 正在看的分頁沒有可匯出的資料（右上角匯出按鈕停用）
    @Published private(set) var isCurrentTabExportDisabled = true

    var event: EventModel { dataSource.event }

    let transactionViewModel: TransactionHistoryViewModel
    let productPerformanceViewModel: ProductPerformanceViewModel
    let salesAnalyticsViewModel: SalesAnalyticsViewModel

    /// 切到還沒算過的分頁時才算（進頁面只算正在看的那一頁）
    @Published var selectedTab: ReportsTab = .transactions {
        didSet { loadSelectedTabIfNeeded() }
    }
    /// 目前時間範圍與資料下，已經算過（或正在背景算）的分頁
    private var loadedTabs: Set<ReportsTab> = []
    /// 最近一次在背景算的分頁（測試用來等它算完）
    private(set) var tabLoadTask: Task<Void, Never>?
    /// 上次計算用的資料版本（`EventDataSource.dataVersion`）
    private var loadedDataVersion = -1
    /// 上次計算用的實際起訖（半開區間）
    private var loadedInterval: DateInterval?
    @Published var currentShareItems: [Any] = []
    @Published var showingExportSuccessAlert = false
    @Published var showingExportFailed = false
    /// 正在產生 Excel（按鈕顯示轉圈、不能重複按）
    @Published private(set) var isExporting = false

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
        self.transactionViewModel = TransactionHistoryViewModel(dataSource: dataSource)
        self.productPerformanceViewModel = ProductPerformanceViewModel(dataSource: dataSource)
        self.salesAnalyticsViewModel = SalesAnalyticsViewModel(dataSource: dataSource)
        self.timeRange = ReportTimeRange(event: dataSource.event, now: Date())
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            guard let self, self.currentTimeRange != nil else { return }
            self.loadAllData()
        }
        // 三個子頁的「現在」跟著報表頁（測試注入一次就好）
        transactionViewModel.now = { [unowned self] in self.now() }
        productPerformanceViewModel.now = { [unowned self] in self.now() }
        salesAnalyticsViewModel.now = { [unowned self] in self.now() }
    }

    /// 進頁面／回到頁面時用：上次載入之後有存檔才重新查 DB，資料或時間範圍有變才重算正在看的那一頁，
    /// 都沒變就沿用上次的結果。
    func reloadAllData() {
        dataSource.reloadIfNeeded()
        // 比實際的起訖日而不是範圍設定：「今日」「最近 30 天」App 開著過夜後起訖日會變
        if dataSource.dataVersion != loadedDataVersion || timeRange != currentTimeRange || timeRange.dateInterval(now: now()) != loadedInterval {
            loadAllData()
        } else {
            loadSelectedTabIfNeeded()
        }
    }

    /// 用目前的 `timeRange` 重算，不查 DB。
    ///
    /// 三張報表共用 `dataSource` 的同一份 `transactions`，切換 timeRange 純粹是
    /// 換記憶體裡的篩選條件，不查 DB。
    func loadAllData() {
        currentTimeRange = timeRange
        loadedDataVersion = dataSource.dataVersion
        loadedInterval = timeRange.dateInterval(now: now())
        loadedTabs = []
        loadSelectedTabIfNeeded()
    }

    /// 交易明細只在記憶體篩選，當下就載入；商品績效、銷售分析在背景算（`tabLoadTask`），
    /// 算完再更新匯出按鈕。切頁當下不做重的計算，滑動切頁不會卡在一半。
    private func loadSelectedTabIfNeeded() {
        guard let range = currentTimeRange, !loadedTabs.contains(selectedTab) else {
            refreshExportDisabled()
            return
        }
        loadedTabs.insert(selectedTab)
        switch selectedTab {
        case .transactions:
            transactionViewModel.loadData(timeRange: range)
            refreshExportDisabled()
        case .performance:
            refreshExportDisabled()
            tabLoadTask = Task { [weak self] in
                await self?.productPerformanceViewModel.loadData(timeRange: range)
                self?.refreshExportDisabled()
            }
        case .analytics:
            refreshExportDisabled()
            tabLoadTask = Task { [weak self] in
                await self?.salesAnalyticsViewModel.loadData(timeRange: range)
                self?.refreshExportDisabled()
            }
        }
    }

    /// 值有變才寫入：切頁時不多觸發一次整頁重畫
    private func refreshExportDisabled() {
        let disabled: Bool
        switch selectedTab {
        case .transactions:
            disabled = transactionViewModel.transactions.isEmpty
        case .performance:
            disabled = productPerformanceViewModel.isExportDisabled
        case .analytics:
            disabled = salesAnalyticsViewModel.isExportDisabled
        }
        if disabled != isCurrentTabExportDisabled {
            isCurrentTabExportDisabled = disabled
        }
    }

    func handleExportSuccess() {
        showingExportSuccessAlert = true
    }

    /// 依目前的分頁產生對應的 Excel，檔案網址放進 `currentShareItems`。
    /// 排版與寫檔在背景執行（上千筆交易要好幾百毫秒），期間 `isExporting` 為 true、不能重複觸發。
    /// 失敗時不分享、顯示失敗提示，回傳 false；產生期間切到別的子頁也回傳 false（不分享）。
    @discardableResult
    func prepareExport() async -> Bool {
        guard !isExporting else { return false }
        isExporting = true
        defer { isExporting = false }

        let current = now()
        let range = currentTimeRange ?? ReportTimeRange(event: dataSource.event, type: .all, now: current)
        let input = ReportInput(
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
        let context = WorkbookContext(event: dataSource.event, range: range, exportedAt: current)
        let tab = selectedTab
        let url = try? await Task.detached(priority: .userInitiated) { () -> URL in
            let exported: ExportedWorkbook
            switch tab {
            case .transactions: exported = ReportWorkbooks.transactions(input, context: context)
            case .performance: exported = ReportWorkbooks.products(input, context: context)
            case .analytics: exported = ReportWorkbooks.sales(input, context: context)
            }
            return try ExportFileStore.writeTemporary(XLSXWriter.data(for: exported.workbook), fileName: exported.fileName)
        }.value

        guard let url else {
            currentShareItems = []
            showingExportFailed = true
            return false
        }
        // 產生期間使用者切到別的子頁：不再跳分享面板（檔案是舊子頁的）
        guard selectedTab == tab else {
            currentShareItems = []
            ExportFileStore.remove(url)
            return false
        }
        currentShareItems = [url]
        return true
    }
}
