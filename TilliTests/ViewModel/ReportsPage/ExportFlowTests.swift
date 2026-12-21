//
//  ExportFlowTests.swift
//  TilliTests
//
//  匯出接線：報表頁三個分頁各自匯出對應的 Excel、管理商品頁匯出庫存 Excel，
//  範圍用目前選的時間範圍，沒資料時停用。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class ExportFlowTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var dataSource: EventDataSource!
    private var eventId: UUID!
    private let calendar = Calendar.current
    /// 固定的「現在」（當天下午 3 點）：測試不讀系統時間
    private lazy var fixedNow = calendar.date(bySettingHour: 15, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_700_000_000))!
    private lazy var today = calendar.startOfDay(for: fixedNow)

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        eventId = UUID()
        event.id = eventId
        event.title = "週末市集"
        event.startDate = calendar.date(byAdding: .day, value: -2, to: today)!
        event.endDate = today
        event.createdAt = event.startDate
        event.currency = "TWD"
        event.dateType = EventDateType.multi.rawValue
        let category = CDCategoryEntity(context: context)
        category.id = UUID(); category.name = "甜點"; category.isDisabled = false; category.sortOrder = 0; category.eventId = event.id
        let product = CDProductEntity(context: context)
        product.id = UUID(); product.eventId = eventId; product.name = "大福"; product.price = NSDecimalNumber(value: 60)
        product.stock = 10; product.categoryId = category.id; product.isDisabled = false; product.sortOrder = 0
        product.createdAt = fixedNow; product.categoryId = category.id
        for offset in [-2, -1] {
            let transaction = CDTransactionEntity(context: context)
            transaction.id = UUID(); transaction.eventId = eventId; transaction.eventTitle = "週末市集"; transaction.currency = "TWD"
            transaction.totalAmount = NSDecimalNumber(value: 60); transaction.paymentMethod = PaymentMethod.cash.rawValue
            transaction.timestamp = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: calendar.date(byAdding: .day, value: offset, to: today)!)!
            transaction.items = [.mock(productId: product.id, name: "大福", price: 60, categoryId: category.id, category: "甜點")]
            transaction.eventId = event.id
        }
        try context.save()

        let model = EventRepository(container: container).fetchEvent(by: eventId)!
        dataSource = EventDataSource(event: model)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container),
            qrCodeRepository: QRCodeRepository(container: container)
        )
    }

    override func tearDown() async throws {
        dataSource = nil
        container = nil
        try await super.tearDown()
    }

    private func exportedFile(of vm: ReportsViewModel) async throws -> (url: URL, reader: XLSXTestReader) {
        let succeeded = await vm.prepareExport()
        XCTAssertTrue(succeeded)
        let url = try XCTUnwrap(vm.currentShareItems.first as? URL)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try XLSXTestReader(data: Data(contentsOf: url)))
    }

    func testEachReportTabExportsItsOwnWorkbook() async throws {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.now = { [fixedNow] in fixedNow }
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()

        let expected: [(ReportsTab, String, [String])] = [
            (.transactions, "xlFileTransactions", ["xlSheetSummary", "xlSheetTransactions", "xlSheetLines", "xlSheetNotes"]),
            (.performance, "xlFileProducts", ["xlSheetSummary", "xlSheetProducts", "xlSheetBundles", "xlSheetCategories", "xlSheetNotes"]),
            (.analytics, "xlFileSales", ["xlSheetSummary", "xlSheetPayments", "xlSheetDaily", "xlSheetHourly", "xlSheetNotes"])
        ]
        for (tab, label, sheets) in expected {
            vm.selectedTab = tab
            let file = try await exportedFile(of: vm)
            XCTAssertEqual(file.url.pathExtension, "xlsx")
            XCTAssertTrue(file.url.lastPathComponent.hasPrefix(String.localized(String.LocalizationValue(label))), file.url.lastPathComponent)
            XCTAssertEqual(file.reader.sheetNames(), sheets.map { String.localized(String.LocalizationValue($0)) }, label)
        }
    }

    func testExportIsNotSharedWhenTheSubTabChangesWhileItIsBeingMade() async throws {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.now = { [fixedNow] in fixedNow }
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()
        vm.selectedTab = .transactions

        let export = Task { await vm.prepareExport() }
        await Task.yield()
        vm.selectedTab = .analytics
        let shared = await export.value

        XCTAssertFalse(shared)
        XCTAssertTrue(vm.currentShareItems.isEmpty)
        XCTAssertFalse(vm.showingExportFailed, "不是失敗，只是不再分享")
    }

    func testPressingExportAgainWhileExportingDoesNothing() async throws {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.now = { [fixedNow] in fixedNow }
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()

        let first = Task { await vm.prepareExport() }
        await Task.yield()
        XCTAssertTrue(vm.isExporting)
        let second = await vm.prepareExport()
        let firstResult = await first.value

        XCTAssertFalse(second)
        XCTAssertTrue(firstResult)
        XCTAssertFalse(vm.isExporting)
    }

    func testExportUsesTheSelectedTimeRange() async throws {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.now = { [fixedNow] in fixedNow }
        var range = ReportTimeRange(event: dataSource.event, type: .custom, now: fixedNow)
        range.customStart = calendar.date(byAdding: .day, value: -1, to: today)!
        range.customEnd = calendar.date(byAdding: .day, value: -1, to: today)!
        vm.timeRange = range
        vm.reloadAllData()
        vm.selectedTab = .analytics

        let file = try await exportedFile(of: vm)
        let summary = file.reader.cells(sheet: 0)

        XCTAssertEqual(summary["B3"]?.text, DateFormatter.standardDate.string(from: range.actualStart(now: fixedNow)), "選單日就只寫一個日期")
        XCTAssertTrue(file.url.lastPathComponent.hasSuffix("_\(compact(range.actualStart(now: fixedNow))).xlsx"), file.url.lastPathComponent)
    }

    func testExportDisabledOnlyWhenTheTabHasNothingToExport() async {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.now = { [fixedNow] in fixedNow }
        var longAgo = ReportTimeRange(event: dataSource.event, type: .custom, now: fixedNow)
        longAgo.customStart = Date(timeIntervalSince1970: 0)
        longAgo.customEnd = Date(timeIntervalSince1970: 1)
        vm.timeRange = longAgo
        vm.reloadAllData()
        await vm.waitForPrefetch()

        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertTrue(vm.isCurrentTabExportDisabled, "\(tab)")
        }
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()
        await vm.waitForPrefetch()
        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertFalse(vm.isCurrentTabExportDisabled, "\(tab)")
        }
    }

    func testInventoryPrepareExportProducesInventoryWorkbook() async throws {
        let vm = InventoryViewModel(dataSource: dataSource)
        vm.updateAccess(.allowAll)
        vm.loadData()

        XCTAssertFalse(vm.isExportDisabled)
        let succeeded = await vm.prepareExport()
        XCTAssertTrue(succeeded)
        let url = try XCTUnwrap(vm.currentShareItems.first as? URL)
        defer { try? FileManager.default.removeItem(at: url) }
        let reader = try XLSXTestReader(data: Data(contentsOf: url))

        XCTAssertTrue(url.lastPathComponent.hasPrefix(String.localized("xlFileInventory")), url.lastPathComponent)
        XCTAssertEqual(reader.sheetNames(), [String.localized("xlSheetInventory"), String.localized("xlSheetInventoryChanges"), String.localized("xlSheetNotes")])
        XCTAssertEqual(vm.currentShareItems.count, 1)
    }

    // MARK: - 會員功能

    func testReportExportIsRefusedForNonMembersOnEveryTab() async {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.now = { [fixedNow] in fixedNow }
        vm.updateAccess(.denyAll)
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()

        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertEqual(vm.exportBlockingFeature(), .exportReport, "\(tab)")
            XCTAssertFalse(vm.isCurrentTabExportDisabled, "被擋時按鈕可按，按了說明原因")
            let succeeded = await vm.prepareExport()
            XCTAssertFalse(succeeded)
            XCTAssertTrue(vm.currentShareItems.isEmpty)
            XCTAssertFalse(vm.showingExportFailed)
        }
        vm.updateAccess(.allowAll)
        XCTAssertNil(vm.exportBlockingFeature())
    }

    func testInventoryExportIsRefusedForNonMembers() async {
        let vm = InventoryViewModel(dataSource: dataSource)
        vm.updateAccess(.denyAll)
        vm.loadData()

        XCTAssertEqual(vm.exportBlockingFeature(), .exportReport)
        let succeeded = await vm.prepareExport()
        XCTAssertFalse(succeeded)
        XCTAssertTrue(vm.currentShareItems.isEmpty)
        XCTAssertFalse(vm.showingExportFailed)
        vm.updateAccess(.allowAll)
        XCTAssertNil(vm.exportBlockingFeature())
    }

    func testLockedTabsAreNotComputedUntilMember() async {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.now = { [fixedNow] in fixedNow }
        vm.updateAccess(.denyAll)
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()
        vm.selectedTab = .performance
        vm.selectedTab = .analytics
        await vm.waitForPrefetch()
        XCTAssertTrue(vm.productPerformanceViewModel.isExportDisabled, "沒有算出內容")
        XCTAssertTrue(vm.salesAnalyticsViewModel.isExportDisabled)
        XCTAssertFalse(vm.transactionViewModel.transactions.isEmpty, "交易明細不鎖")

        vm.updateAccess(.allowAll)
        await vm.waitForPrefetch()
        XCTAssertFalse(vm.productPerformanceViewModel.isExportDisabled)
        XCTAssertFalse(vm.salesAnalyticsViewModel.isExportDisabled)
    }

    // MARK: - 看廣告得到的那一次

    func testReportExportUsesUpThePassOnlyAfterSharing() async {
        let recorder = PassUseRecorder()
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.now = { [fixedNow] in fixedNow }
        vm.updateAccess(recorder.access(allowing: [.exportReport]))
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()

        let succeeded = await vm.prepareExport()
        XCTAssertTrue(succeeded)
        XCTAssertEqual(recorder.used, [], "只是打開分享面板，取消的話這一次保留")
        vm.handleExportSuccess()
        XCTAssertEqual(recorder.used, [.exportReport])
    }

    func testInventoryExportUsesUpThePassOnlyAfterSharing() async {
        let recorder = PassUseRecorder()
        let vm = InventoryViewModel(dataSource: dataSource)
        vm.updateAccess(recorder.access(allowing: [.exportReport]))
        vm.loadData()

        let succeeded = await vm.prepareExport()
        XCTAssertTrue(succeeded)
        XCTAssertEqual(recorder.used, [])
        vm.handleExportSuccess()
        XCTAssertEqual(recorder.used, [.exportReport])
    }

    /// 被擋的時候也要知道有沒有東西可匯出：沒有就不播廣告，免得看完卻不能用
    func testLockedTabStillKnowsWhetherThereIsDataToExport() async {
        let vm = ReportsViewModel(dataSource: dataSource)
        vm.now = { [fixedNow] in fixedNow }
        vm.updateAccess(.denyAll)
        vm.timeRange = ReportTimeRange(event: dataSource.event, type: .all, now: fixedNow)
        vm.reloadAllData()
        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertTrue(vm.hasDataToExport, "\(tab)")
        }

        vm.updateAccess(PassUseRecorder().access(allowing: [.exportReport]))
        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertFalse(vm.isCurrentTabExportDisabled, "看完匯出的廣告，鎖著的分頁也能匯出：\(tab)")
        }

        var longAgo = ReportTimeRange(event: dataSource.event, type: .custom, now: fixedNow)
        longAgo.customStart = Date(timeIntervalSince1970: 0)
        longAgo.customEnd = Date(timeIntervalSince1970: 1)
        vm.timeRange = longAgo
        vm.reloadAllData()
        for tab in ReportsTab.allCases {
            vm.selectedTab = tab
            XCTAssertFalse(vm.hasDataToExport, "\(tab)")
            XCTAssertTrue(vm.isCurrentTabExportDisabled, "\(tab)")
        }
    }

    private func compact(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd"
        return formatter.string(from: date)
    }
}
