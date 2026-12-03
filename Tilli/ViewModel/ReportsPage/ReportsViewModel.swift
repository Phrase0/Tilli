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
    /// 目前選的時間範圍：匯入後停在報表頁時用它重算
    private var currentTimeRange: ReportTimeRange?
    /// 匯入後資料源重新載入時，停在報表頁也重算（跟著這個物件釋放而取消）
    private var importObserver: AnyCancellable?

    var event: EventModel { dataSource.event }

    let transactionViewModel: TransactionHistoryViewModel
    let productPerformanceViewModel: ProductPerformanceViewModel
    let salesAnalyticsViewModel: SalesAnalyticsViewModel

    @Published var selectedTab: ReportsTab = .transactions
    @Published var currentShareItems: [Any] = []
    @Published var showingExportSuccessAlert = false
    @Published var showingExportFailed = false

    init(dataSource: EventDataSource) {
        self.dataSource = dataSource
        self.transactionViewModel = TransactionHistoryViewModel(dataSource: dataSource)
        self.productPerformanceViewModel = ProductPerformanceViewModel(dataSource: dataSource)
        self.salesAnalyticsViewModel = SalesAnalyticsViewModel(dataSource: dataSource)
        importObserver = dataSource.didReloadAfterImport.sink { [weak self] in
            guard let self, let range = self.currentTimeRange else { return }
            self.loadAllData(timeRange: range)
        }
    }

    /// 重新查 DB 一次，再讓三張報表各自重算（進頁面／回到頁面時用）
    func reloadAllData(timeRange: ReportTimeRange) {
        dataSource.reload()
        loadAllData(timeRange: timeRange)
    }

    /// 只重算，不查 DB。
    ///
    /// 三張報表共用 `dataSource` 的同一份 `transactions`，切換 timeRange 純粹是
    /// 換記憶體裡的篩選條件，不查 DB。
    func loadAllData(timeRange: ReportTimeRange) {
        currentTimeRange = timeRange
        transactionViewModel.loadData(timeRange: timeRange)
        productPerformanceViewModel.loadData(timeRange: timeRange)
        salesAnalyticsViewModel.loadData(timeRange: timeRange)
        objectWillChange.send()
    }

    func isCurrentTabExportDisabled() -> Bool {
        switch selectedTab {
        case .transactions:
            return transactionViewModel.transactions.isEmpty
        case .performance:
            return productPerformanceViewModel.isExportDisabled
        case .analytics:
            return salesAnalyticsViewModel.isExportDisabled
        }
    }

    func handleExportSuccess() {
        showingExportSuccessAlert = true
    }

    /// 依目前的分頁產生對應的 Excel，檔案網址放進 `currentShareItems`。
    /// 失敗時不分享、顯示失敗提示，回傳 false。
    @discardableResult
    func prepareExport() -> Bool {
        let range = currentTimeRange ?? ReportTimeRange(event: dataSource.event, type: .all)
        let input = ReportInput(
            event: dataSource.event,
            products: dataSource.products,
            categories: dataSource.categories,
            transactions: dataSource.allTransactions(in: range.dateInterval),
            voidIndex: dataSource.voidIndex,
            qrCodes: dataSource.qrCodes,
            range: range
        )
        let context = WorkbookContext(event: dataSource.event, range: range)
        let exported: ExportedWorkbook
        switch selectedTab {
        case .transactions: exported = ReportWorkbooks.transactions(input, context: context)
        case .performance: exported = ReportWorkbooks.products(input, context: context)
        case .analytics: exported = ReportWorkbooks.sales(input, context: context)
        }
        do {
            currentShareItems = [try XLSXWriter.write(exported.workbook, fileName: exported.fileName)]
            return true
        } catch {
            currentShareItems = []
            showingExportFailed = true
            return false
        }
    }
}
