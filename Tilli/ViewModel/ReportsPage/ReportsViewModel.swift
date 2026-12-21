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
    /// 正在看的分頁沒有可匯出的資料（右上角匯出按鈕停用）。畫面畫的時候才判斷、不存起來：
    /// 切頁當下若寫入一個 `@Published` 值，整個工作區會重畫，滑動切頁會停在一半
    /// 匯出被擋時按鈕維持可按，按了看廣告或開付費牆
    var isCurrentTabExportDisabled: Bool {
        exportBlockingFeature() == nil && !hasDataToExport
    }

    /// 正在看的分頁有沒有東西可匯出；被擋的時候也能判斷，沒有東西就不播廣告。
    /// 鎖住的分頁沒有算報表，直接看範圍內的交易（銷售分析的 Excel 也列出作廢的）
    var hasDataToExport: Bool {
        let isLocked = lockedFeature(of: selectedTab) != nil
        let interval = timeRange.dateInterval(now: now())
        switch selectedTab {
        case .transactions: return !transactionViewModel.transactions.isEmpty
        case .performance: return isLocked ? !dataSource.transactions(in: interval).isEmpty : !productPerformanceViewModel.isExportDisabled
        case .analytics: return isLocked ? !dataSource.allTransactions(in: interval).isEmpty : !salesAnalyticsViewModel.isExportDisabled
        }
    }

    var event: EventModel { dataSource.event }

    let transactionViewModel: TransactionHistoryViewModel
    let productPerformanceViewModel: ProductPerformanceViewModel
    let salesAnalyticsViewModel: SalesAnalyticsViewModel

    /// 切頁只在那一頁還沒算、也沒在背景算時才當下算（一般進頁面時已經在背景算好）
    @Published var selectedTab: ReportsTab = .transactions {
        didSet { loadSelectedTabIfNeeded() }
    }
    /// 目前時間範圍與資料下，已經算好的分頁
    private var loadedTabs: Set<ReportsTab> = []
    /// 正在背景算的分頁
    private var pendingTabs: Set<ReportsTab> = []
    /// 每次重算加一；背景算完時不是最新一次就不記成已算好
    private var loadGeneration = 0
    /// 最近一次在背景預先算其他分頁的工作（測試用來等它算完）
    private(set) var prefetchTask: Task<Void, Never>?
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
    ///
    /// 交易明細（只在記憶體篩選，很輕）與正在看的那一頁當下算；其他分頁立刻在背景算好。
    /// 滑動切頁時頁面內容若在滑到一半時才被換掉，翻頁動畫會停在一半，所以要在滑過去之前就算好。
    func loadAllData() {
        currentTimeRange = timeRange
        loadedDataVersion = dataSource.dataVersion
        loadedInterval = timeRange.dateInterval(now: now())
        loadedTabs = []
        pendingTabs = []
        loadGeneration += 1
        prefetchTask?.cancel()
        loadSelectedTabIfNeeded()
        if !loadedTabs.contains(.transactions), let range = currentTimeRange {
            transactionViewModel.loadData(timeRange: range)
            loadedTabs.insert(.transactions)
        }
        prefetchRemainingTabs()
        // 匯出按鈕狀態跟著新的結果（匯入後重算時沒有其他 `@Published` 變動）
        objectWillChange.send()
    }

    /// 還沒算也沒在背景算的分頁，當下就算（例如還沒預先算完就點過去）
    private func loadSelectedTabIfNeeded() {
        guard let range = currentTimeRange, lockedFeature(of: selectedTab) == nil,
              !loadedTabs.contains(selectedTab), !pendingTabs.contains(selectedTab) else { return }
        switch selectedTab {
        case .transactions: transactionViewModel.loadData(timeRange: range)
        case .performance: productPerformanceViewModel.loadData(timeRange: range)
        case .analytics: salesAnalyticsViewModel.loadData(timeRange: range)
        }
        loadedTabs.insert(selectedTab)
    }

    /// 商品績效、銷售分析中還沒算的，先清掉舊結果再依序在背景算；算完的是正在看的分頁就更新匯出按鈕
    private func prefetchRemainingTabs() {
        guard let range = currentTimeRange else { return }
        let tabs = [ReportsTab.performance, .analytics].filter {
            !loadedTabs.contains($0) && !pendingTabs.contains($0) && lockedFeature(of: $0) == nil
        }
        guard !tabs.isEmpty else { return }
        let generation = loadGeneration
        pendingTabs.formUnion(tabs)
        // 這時它們不在畫面上：清掉舊範圍的結果，滑過去看到的是載入中，不是舊數字
        for tab in tabs {
            switch tab {
            case .performance: productPerformanceViewModel.discardReport()
            case .analytics: salesAnalyticsViewModel.discardReport()
            case .transactions: break
            }
        }
        prefetchTask = Task { [weak self] in
            for tab in tabs {
                guard let self, generation == self.loadGeneration else { return }
                switch tab {
                case .performance: await self.productPerformanceViewModel.loadDataInBackground(timeRange: range)
                case .analytics: await self.salesAnalyticsViewModel.loadDataInBackground(timeRange: range)
                case .transactions: break
                }
                guard generation == self.loadGeneration else { return }
                self.pendingTabs.remove(tab)
                self.loadedTabs.insert(tab)
                if tab == self.selectedTab { self.objectWillChange.send() }
            }
        }
    }

    // MARK: - 會員功能

    /// 由工作區注入；注入前一律不能匯出
    private var access = FeatureAccess.denied

    func updateAccess(_ access: FeatureAccess) {
        self.access = access
        // 剛成為會員：補算之前沒算的分頁
        if currentTimeRange != nil {
            loadSelectedTabIfNeeded()
            prefetchRemainingTabs()
        }
        objectWillChange.send()
    }

    /// Excel 匯出被哪個會員功能擋住；能匯出時為 nil
    func exportBlockingFeature() -> MembershipFeature? {
        access.isAllowed(.exportReport) ? nil : .exportReport
    }

    /// 這個分頁需要會員、現在不能看：不計算，畫面改顯示說明
    func lockedFeature(of tab: ReportsTab) -> MembershipFeature? {
        let feature: MembershipFeature
        switch tab {
        case .transactions: return nil
        case .performance: feature = .productPerformance
        case .analytics: feature = .salesAnalytics
        }
        return access.isAllowed(feature) ? nil : feature
    }

    /// 分享完成：看廣告得到的那一次到這裡才用掉，取消分享不算
    func handleExportSuccess() {
        access.consume(.exportReport)
        showingExportSuccessAlert = true
    }

    /// 依目前的分頁產生對應的 Excel，檔案網址放進 `currentShareItems`。
    /// 排版與寫檔在背景執行（上千筆交易要好幾百毫秒），期間 `isExporting` 為 true、不能重複觸發。
    /// 失敗時不分享、顯示失敗提示，回傳 false；產生期間切到別的子頁也回傳 false（不分享）。
    @discardableResult
    func prepareExport() async -> Bool {
        guard exportBlockingFeature() == nil, !isExporting else { return false }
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
