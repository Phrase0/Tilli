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
        viewModel.loadData()
        let daifuku = try XCTUnwrap(fixture.productIds["大福"])
        XCTAssertTrue(viewModel.inventoryItems.contains { $0.id == daifuku })

        try importDeletes("大福")
        waitUntil { !viewModel.inventoryItems.contains { $0.id == daifuku } }

        XCTAssertFalse(viewModel.inventoryItems.contains { $0.id == daifuku })
    }

    func testReportsPageShowsTransactionsMergedByImport() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        let range = ReportTimeRange(event: dataSource.event)
        viewModel.reloadAllData(timeRange: range)
        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)

        let productId = try XCTUnwrap(fixture.productIds["大福"])
        let item = SummaryItemModel.mock(productId: productId, name: "大福", price: 50,
                                         categoryId: fixture.categoryIds["甜點"]!, quantity: 1, timestamp: Date())
        let tx = CDTransactionEntity(context: fixture.container.viewContext)
        tx.update(from: TransactionModel.mock(eventId: fixture.eventId, eventTitle: "測試場次", items: [item],
                                              totalAmount: 50, timestamp: Date()),
                  context: fixture.container.viewContext)
        try fixture.container.viewContext.save()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        waitUntil { !viewModel.transactionViewModel.transactions.isEmpty }

        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }
}
