//
//  ProductPerformanceViewModelTests.swift
//  TilliTests
//
//  商品績效的畫面狀態：排行與類別依金額／數量切換、占比跟著切換、未售出、空狀態、
//  商品與類別顯示目前的名稱（已刪除用交易快照）。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class ProductPerformanceViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventId: UUID!
    private var dessertId: UUID!, drinkId: UUID!
    private var cookieId: UUID!, coffeeId: UUID!, stickerId: UUID!, oldItemId: UUID!
    private let bundle = BundleModel.fixedMock(name: "午茶套餐", price: 100)

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    /// 餅乾（甜點）賣 5 個單價 10、咖啡（飲品）賣 1 個單價 100；貼紙沒賣過、舊商品下架且沒賣過。
    /// `bundleConfigured`：場次有一個套餐設定；`bundleSold`：另有一筆套餐交易（餅乾＋咖啡各 1，優惠 10）。
    private func makeViewModel(bundleConfigured: Bool = false, bundleSold: Bool = false,
                               cookieName: String = "餅乾", cookieDeleted: Bool = false,
                               dessertName: String = "甜點", dessertDeleted: Bool = false) async throws -> ProductPerformanceViewModel {
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        eventId = UUID()
        event.id = eventId
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        if bundleConfigured { event.insertBundles([bundle]) }

        func makeCategory(_ name: String, order: Int16, deleted: Bool = false) -> CDCategoryEntity {
            let category = CDCategoryEntity(context: context)
            category.id = UUID()
            category.name = name
            category.isDisabled = false
            category.sortOrder = order
            category.eventId = event.id
            if deleted { category.deletedAt = Date() }
            return category
        }
        func makeProduct(_ name: String, _ category: CDCategoryEntity, order: Int16, disabled: Bool = false, deleted: Bool = false) -> CDProductEntity {
            let product = CDProductEntity(context: context)
            product.id = UUID()
            product.eventId = eventId
            product.name = name
            product.price = NSDecimalNumber(value: 100)
            product.stock = 10
            product.categoryId = category.id
            product.isDisabled = disabled
            product.sortOrder = order
            product.createdAt = Date()
            if deleted { product.deletedAt = Date() }
            return product
        }
        let dessert = makeCategory(dessertName, order: 0, deleted: dessertDeleted)
        let drink = makeCategory("飲品", order: 1)
        dessertId = dessert.id; drinkId = drink.id
        let cookie = makeProduct(cookieName, dessert, order: 0, deleted: cookieDeleted)
        let coffee = makeProduct("咖啡", drink, order: 1)
        let sticker = makeProduct("貼紙", drink, order: 2)
        let old = makeProduct("舊商品", drink, order: 3, disabled: true)
        cookieId = cookie.id; coffeeId = coffee.id; stickerId = sticker.id; oldItemId = old.id

        func makeTransaction(_ items: [SummaryItemModel], total: Decimal) {
            let transaction = CDTransactionEntity(context: context)
            transaction.id = UUID()
            transaction.eventId = eventId
            transaction.eventTitle = event.title
            transaction.currency = "TWD"
            transaction.totalAmount = NSDecimalNumber(decimal: total)
            transaction.paymentMethod = PaymentMethod.cash.rawValue
            transaction.timestamp = Date()
            transaction.items = items
            transaction.eventId = event.id
        }
        makeTransaction([.mock(productId: cookie.id, name: "餅乾", price: 10, categoryId: dessert.id, category: "甜點", quantity: 5)], total: 50)
        makeTransaction([.mock(productId: coffee.id, name: "咖啡", price: 100, categoryId: drink.id, category: "飲品", quantity: 1)], total: 100)
        if bundleSold {
            var a = SummaryItemModel.mock(productId: cookie.id, name: "餅乾", price: 10, categoryId: dessert.id, category: "甜點",
                                          quantity: 1, bundleId: bundle.id, bundleName: bundle.name, bundleDiscount: 2, bundleKind: .fixed)
            a.allocatedDiscount = 2
            var b = SummaryItemModel.mock(productId: coffee.id, name: "咖啡", price: 100, categoryId: drink.id, category: "飲品",
                                          quantity: 1, bundleId: bundle.id, bundleName: bundle.name, bundleDiscount: 8, bundleKind: .fixed)
            b.allocatedDiscount = 8
            makeTransaction([a, b], total: 100)
        }
        try context.save()

        let model = EventRepository(container: container).fetchEvent(by: eventId)!
        let dataSource = EventDataSource(event: model)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        let viewModel = ProductPerformanceViewModel(dataSource: dataSource)
        await viewModel.loadData()
        return viewModel
    }

    // MARK: - 排行與占比

    func testRankingSortsByChosenMetricAndRecomputesPercentages() async throws {
        let vm = try await makeViewModel()

        XCTAssertEqual(vm.rankedProducts.map(\.name), ["咖啡", "餅乾"])
        XCTAssertEqual(vm.rankingPercentages(), [67, 33])

        vm.rankingMetric = .count
        XCTAssertEqual(vm.rankedProducts.map(\.name), ["餅乾", "咖啡"])
        XCTAssertEqual(vm.rankingPercentages(), [83, 17])
    }

    func testBarFractionIsRelativeToTheTopProductForTheChosenMetric() async throws {
        let vm = try await makeViewModel()

        for metric in [ReportMetric.amount, .count] {
            vm.rankingMetric = metric
            let rows = vm.rankedProducts
            let value: (ProductRow) -> Double = { metric == .amount ? MoneyHelper.toChartDouble($0.net) : Double($0.quantity) }
            let top = try XCTUnwrap(rows.map(value).max())
            XCTAssertEqual(vm.barFraction(for: rows[0]), 1, "\(metric)")
            for row in rows {
                XCTAssertEqual(vm.barFraction(for: row), value(row) / top, accuracy: 0.0001, "\(metric)")
            }
        }
        XCTAssertLessThan(vm.barFraction(for: vm.rankedProducts[1]), 1)
    }

    func testRankingPercentagesAlwaysSumToHundred() async throws {
        let vm = try await makeViewModel(bundleSold: true)

        for metric in [ReportMetric.amount, .count] {
            vm.rankingMetric = metric
            XCTAssertEqual(vm.rankingPercentages().reduce(0, +), 100, "\(metric)")
        }
    }

    func testCategoryMetricSwitchReordersAndRecomputesPercentages() async throws {
        let vm = try await makeViewModel()

        XCTAssertEqual(vm.rankedCategories.map(\.name), ["飲品", "甜點"])
        XCTAssertEqual(vm.categoryPercentages(), [67, 33])

        vm.categoryMetric = .count
        XCTAssertEqual(vm.rankedCategories.map(\.name), ["甜點", "飲品"])
        XCTAssertEqual(vm.categoryPercentages(), [83, 17])
    }

    func testTotalQuantityCountsEveryUnitSold() async throws {
        let q6 = try await makeViewModel().totalQuantity
        XCTAssertEqual(q6, 6)
        let q8 = try await makeViewModel(bundleSold: true).totalQuantity
        XCTAssertEqual(q8, 8)
    }

    // MARK: - 套餐／組合與未售出

    func testBundleSectionHiddenWhenEventHasNoBundles() async throws {
        let vm = try await makeViewModel()

        XCTAssertFalse(vm.showsBundleSection)
        XCTAssertFalse(vm.report?.unsold.contains { $0.isBundle } ?? true)
    }

    func testBundleSectionShowsOnlyBundlesThatSold() async throws {
        let unsold = try await makeViewModel(bundleConfigured: true)
        XCTAssertFalse(unsold.showsBundleSection, "設定了但沒賣出，不顯示成效區")

        let sold = try await makeViewModel(bundleConfigured: true, bundleSold: true)
        XCTAssertTrue(sold.showsBundleSection)
        XCTAssertEqual(sold.visibleBundles.first?.count, 1)
        XCTAssertEqual(sold.visibleBundles.first?.net, 100)
    }

    func testUnsoldListIncludesBundlesAndDisabledFlag() async throws {
        let vm = try await makeViewModel(bundleConfigured: true)
        let unsold = try XCTUnwrap(vm.report?.unsold)

        XCTAssertEqual(Set(unsold.map(\.name)), ["貼紙", "舊商品", "午茶套餐"])
        XCTAssertEqual(unsold.first { $0.name == "舊商品" }?.isDisabled, true)
        XCTAssertEqual(unsold.first { $0.name == "午茶套餐" }?.isBundle, true)
        XCTAssertEqual(unsold.map(\.name), ["貼紙", "舊商品", "午茶套餐"], "商品依商品排序，套餐排在後面")
    }

    func testSoldAndUnsoldProductsTogetherCoverAllProducts() async throws {
        let vm = try await makeViewModel()
        let report = try XCTUnwrap(vm.report)

        XCTAssertEqual(report.products.count + report.unsold.filter { !$0.isBundle }.count, 4,
                       "每個商品只會出現在其中一區，且不能漏掉任何一個")
    }

    // MARK: - 空狀態

    func testEmptyStateWhenNoSalesInRange() async throws {
        let vm = try await makeViewModel()
        XCTAssertTrue(vm.hasSalesInRange)
        XCTAssertFalse(vm.isExportDisabled)

        var longAgo = ReportTimeRange(event: vm.event, type: .custom, now: Date())
        longAgo.customStart = Date(timeIntervalSince1970: 0)
        longAgo.customEnd = Date(timeIntervalSince1970: 1)
        await vm.loadData(timeRange: longAgo)

        XCTAssertFalse(vm.hasSalesInRange)
        XCTAssertTrue(vm.isExportDisabled)
        XCTAssertTrue(vm.rankedProducts.isEmpty)
        XCTAssertEqual(vm.report?.unsold.count, 4, "沒有交易時所有商品都是未售出")
    }

    func testToggleExpansionKeepsRowsIndependent() async throws {
        let vm = try await makeViewModel()

        vm.toggleExpansion("a")
        vm.toggleExpansion("b")
        vm.toggleExpansion("a")

        XCTAssertEqual(vm.expandedKeys, ["b"])
    }

    // MARK: - 目前名稱

    func testRankingShowsCurrentProductNameAfterRename() async throws {
        let vm = try await makeViewModel(cookieName: "巧克力餅乾")

        XCTAssertEqual(vm.rankedProducts.first { $0.productId == cookieId }?.name, "巧克力餅乾")
    }

    func testRankingShowsSnapshotNameForDeletedProduct() async throws {
        let vm = try await makeViewModel(cookieName: "巧克力餅乾", cookieDeleted: true)

        XCTAssertEqual(vm.rankedProducts.first { $0.productId == cookieId }?.name, "餅乾")
    }

    func testCategoriesShowCurrentNameOrSnapshotWhenDeleted() async throws {
        let renamed = try await makeViewModel(dessertName: "和菓子")
        XCTAssertEqual(renamed.rankedCategories.map(\.name).sorted(), ["和菓子", "飲品"])
        let deleted = try await makeViewModel(dessertName: "和菓子", dessertDeleted: true)
        XCTAssertEqual(deleted.rankedCategories.map(\.name).sorted(), ["甜點", "飲品"])
    }
}
