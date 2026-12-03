//
//  EventDataSourceStaleTests.swift
//  TilliTests
//
//  資料沒變就不重新讀：任何 Core Data 存檔（含幫手匯入）都會讓資料源變成「過期」，
//  沒有存檔就沿用上次載入的結果。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class EventDataSourceStaleTests: XCTestCase {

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

    private func saveTransaction() throws {
        let productId = try XCTUnwrap(fixture.productIds["大福"])
        let item = SummaryItemModel.mock(productId: productId, name: "大福", price: 50,
                                         categoryId: fixture.categoryIds["甜點"]!, quantity: 1, timestamp: Date())
        let tx = CDTransactionEntity(context: fixture.container.viewContext)
        tx.update(from: TransactionModel.mock(eventId: fixture.eventId, eventTitle: "測試場次", items: [item],
                                              totalAmount: 50, timestamp: Date()),
                  context: fixture.container.viewContext)
        try fixture.container.viewContext.save()
    }

    func testReloadIfNeededDoesNothingWhenNothingWasSaved() {
        let version = dataSource.dataVersion

        dataSource.reloadIfNeeded()

        XCTAssertEqual(dataSource.dataVersion, version)
    }

    func testAnySaveMakesTheNextReloadIfNeededReadTheNewData() throws {
        let version = dataSource.dataVersion
        XCTAssertTrue(dataSource.allTransactions.isEmpty)

        try saveTransaction()   // 例如幫手的交易被匯入合併
        dataSource.reloadIfNeeded()

        XCTAssertEqual(dataSource.allTransactions.count, 1)
        XCTAssertEqual(dataSource.dataVersion, version + 1)
        dataSource.reloadIfNeeded()
        XCTAssertEqual(dataSource.dataVersion, version + 1, "讀完之後沒有新存檔就不再讀")
    }

    func testForcedReloadAlwaysReads() {
        let version = dataSource.dataVersion

        dataSource.reload()

        XCTAssertEqual(dataSource.dataVersion, version + 1)
    }
}
