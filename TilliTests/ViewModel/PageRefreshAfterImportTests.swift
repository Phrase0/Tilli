//
//  PageRefreshAfterImportTests.swift
//  TilliTests
//
//  匯入寫入後（localDataDidChange），停在場次工作區的收銀、管理商品、報表頁不用切頁就顯示新資料：
//  例如擁有者刪掉的商品，幫手合併後馬上從畫面消失。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class PageRefreshAfterImportTests: XCTestCase {

    private var fixture: SectionFixture!
    private var dataSource: EventDataSource!

    override func setUp() async throws {
        try await super.setUp()
        fixture = try SectionFixture()
        dataSource = try fixture.makeDataSource()
    }

    override func tearDown() async throws {
        dataSource = nil
        fixture = nil
        try await super.tearDown()
    }

    /// 模擬匯入：直接改資料庫後發送 localDataDidChange
    private func importDeletes(_ name: String) throws {
        let request = CDProductEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", fixture.productIds[name]! as CVarArg)
        let entity = try XCTUnwrap(fixture.container.viewContext.fetch(request).first)
        entity.deletedAt = Date()
        try fixture.container.viewContext.save()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
    }

    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    func testPOSPageDropsProductDeletedByImport() throws {
        let viewModel = POSViewModel(dataSource: dataSource, defaults: UserDefaults(suiteName: "PageRefreshAfterImportTests")!)
        viewModel.loadProducts()
        let daifuku = try XCTUnwrap(fixture.productIds["大福"])
        XCTAssertTrue(viewModel.products.contains { $0.id == daifuku })

        try importDeletes("大福")
        waitUntil { !viewModel.products.contains { $0.id == daifuku } }

        XCTAssertFalse(viewModel.products.contains { $0.id == daifuku })
    }

    func testInventoryPageDropsProductDeletedByImport() throws {
        let viewModel = InventoryViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        viewModel.loadData()
        let daifuku = try XCTUnwrap(fixture.productIds["大福"])
        XCTAssertTrue(viewModel.sections.flatMap(\.products).contains { $0.id == daifuku })

        try importDeletes("大福")
        waitUntil { !viewModel.sections.flatMap(\.products).contains { $0.id == daifuku } }

        XCTAssertFalse(viewModel.sections.flatMap(\.products).contains { $0.id == daifuku })
    }

    func testReportsPageShowsTransactionsMergedByImport() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        let range = ReportTimeRange(event: dataSource.event, now: Date())
        viewModel.timeRange = range
        viewModel.reloadAllData()
        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)

        let productId = try XCTUnwrap(fixture.productIds["大福"])
        let item = SummaryItemModel.mock(productId: productId, name: "大福", price: 50,
                                         categoryId: fixture.categoryIds["甜點"]!, quantity: 1, timestamp: Date())
        let tx = CDTransactionEntity.make(from: TransactionModel.mock(eventId: fixture.eventId, eventTitle: "測試場次", items: [item],
                                              totalAmount: 50, timestamp: Date()), in: fixture.container.viewContext)
        try fixture.container.viewContext.save()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        waitUntil { !viewModel.transactionViewModel.transactions.isEmpty }

        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }

    private func saveHelperTransaction() throws {
        let productId = try XCTUnwrap(fixture.productIds["大福"])
        let item = SummaryItemModel.mock(productId: productId, name: "大福", price: 50,
                                         categoryId: fixture.categoryIds["甜點"]!, quantity: 1, timestamp: Date())
        let tx = CDTransactionEntity.make(from: TransactionModel.mock(eventId: fixture.eventId, eventTitle: "測試場次", items: [item],
                                              totalAmount: 50, timestamp: Date()), in: fixture.container.viewContext)
        try fixture.container.viewContext.save()
    }

    /// 幫手的交易合併進來之後再進報表頁：不靠通知，存檔就算資料變了
    func testReportsPageReloadsWhenSomethingWasSavedSinceLastVisit() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        let range = ReportTimeRange(event: dataSource.event, now: Date())
        viewModel.timeRange = range
        viewModel.reloadAllData()
        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)

        try saveHelperTransaction()
        viewModel.timeRange = range
        viewModel.reloadAllData()

        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }

    /// 什麼都沒存、範圍也沒變：回到報表頁沿用上次的計算，不重算
    func testReportsPageDoesNotRecomputeWhenNothingChanged() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        let range = ReportTimeRange(event: dataSource.event, now: Date())
        try saveHelperTransaction()
        viewModel.timeRange = range
        viewModel.reloadAllData()
        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)

        viewModel.transactionViewModel.transactions = []   // 標記：若重算了這裡會變回 1
        viewModel.timeRange = range
        viewModel.reloadAllData()

        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)
    }

    func testReportsPageRecomputesWhenTheRangeChanges() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        try saveHelperTransaction()
        viewModel.timeRange = ReportTimeRange(event: dataSource.event, now: Date())
        viewModel.reloadAllData()
        viewModel.transactionViewModel.transactions = []

        viewModel.timeRange = ReportTimeRange(event: dataSource.event, type: .recent7, now: Date())

        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }

    /// 停在別的分頁時匯入，其他分頁也用匯入後的資料重算
    func testSwitchingTabAfterImportShowsTheImportedData() async throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.updateAccess(.allowAll)
        let range = ReportTimeRange(event: dataSource.event, now: Date())
        viewModel.timeRange = range
        viewModel.reloadAllData()

        try saveHelperTransaction()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        // async 測試裡不能轉 RunLoop 等通知：改成讓出主執行緒等匯入後的重算
        let deadline = Date().addingTimeInterval(3)
        while viewModel.transactionViewModel.transactions.isEmpty, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        await viewModel.waitForPrefetch()
        viewModel.selectedTab = .analytics

        XCTAssertEqual(viewModel.salesAnalyticsViewModel.report?.count, 1)
    }
}
