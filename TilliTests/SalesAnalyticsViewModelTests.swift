//
//  SalesAnalyticsViewModelTests.swift
//  TilliTests
//
//  銷售分析的畫面狀態：每日／每月切換的 60 天規則、付款方式占比跟著金額／筆數、選取與重設。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class SalesAnalyticsViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private let calendar = Calendar.current
    private lazy var today = calendar.startOfDay(for: Date())

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    /// 建一個場次與幾筆交易（金額、付款方式、日期），回傳載入好的 ViewModel
    private func makeViewModel(dateType: EventDateType, start: Date, end: Date?,
                               sales: [(Decimal, PaymentMethod, Date)] = []) throws -> SalesAnalyticsViewModel {
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        let eventId = UUID()
        event.id = eventId
        event.title = "測試場次"
        event.startDate = start
        event.endDate = end
        event.createdAt = start
        event.currency = "TWD"
        event.dateType = dateType.rawValue
        for (amount, method, date) in sales {
            let transaction = CDTransactionEntity(context: context)
            transaction.id = UUID()
            transaction.eventId = eventId
            transaction.eventTitle = event.title
            transaction.currency = "TWD"
            transaction.totalAmount = NSDecimalNumber(decimal: amount)
            transaction.paymentMethod = method.rawValue
            transaction.timestamp = date
            transaction.items = []
            transaction.eventId = event.id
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
        return SalesAnalyticsViewModel(dataSource: dataSource)
    }

    func testMonthToggleAppearsOnlyAfterSixtyDays() throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)

        var sixty = ReportTimeRange(event: vm.event, type: .custom, now: Date())
        sixty.customStart = day(-59); sixty.customEnd = day(0)
        vm.loadData(timeRange: sixty)
        XCTAssertFalse(vm.showsMonthToggle)

        var sixtyOne = ReportTimeRange(event: vm.event, type: .custom, now: Date())
        sixtyOne.customStart = day(-60); sixtyOne.customEnd = day(0)
        vm.loadData(timeRange: sixtyOne)
        XCTAssertTrue(vm.showsMonthToggle)
    }

    func testMonthlyModeOnlyAppliesWhenToggleIsShown() throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)
        vm.trendMode = .monthly

        var short = ReportTimeRange(event: vm.event, type: .custom, now: Date())
        short.customStart = day(-10); short.customEnd = day(0)
        vm.loadData(timeRange: short)
        XCTAssertFalse(vm.isMonthly, "60 天內沒有每月檢視，就算之前選了每月")

        var long = ReportTimeRange(event: vm.event, type: .custom, now: Date())
        long.customStart = day(-70); long.customEnd = day(0)
        vm.loadData(timeRange: long)
        XCTAssertTrue(vm.isMonthly)
    }

    func testPaymentPercentagesFollowMetricAndSumToHundred() throws {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)!
        let vm = try makeViewModel(dateType: .single, start: today, end: nil, sales: [
            (100, .cash, noon), (200, .cash, noon), (100, .ePayment, noon)
        ])
        vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: Date()))

        XCTAssertEqual(vm.paymentGroups.map(\.method), [.cash, .ePayment])
        XCTAssertEqual(vm.paymentPercentages(), [75, 25])

        vm.paymentMetric = .count
        XCTAssertEqual(vm.paymentPercentages(), [67, 33])
        XCTAssertEqual(vm.paymentPercentages().reduce(0, +), 100)
    }

    func testDailyRevenueHiddenForSingleDayEventAndShownForMultiDay() throws {
        let single = try makeViewModel(dateType: .single, start: today, end: nil)
        single.loadData(timeRange: ReportTimeRange(event: single.event, type: .all, now: Date()))
        XCTAssertFalse(single.showsDailyRevenue)

        let multi = try makeViewModel(dateType: .multi, start: day(-2), end: today)
        multi.loadData(timeRange: ReportTimeRange(event: multi.event, type: .all, now: Date()))
        XCTAssertTrue(multi.showsDailyRevenue)
    }

    func testSelectingABarSelectsThatHourAndSelectingItAgainClearsIt() throws {
        let vm = try makeViewModel(dateType: .single, start: today, end: nil)

        vm.selectHour(14)
        XCTAssertEqual(vm.selectedHour, 14)
        vm.selectHour(14)
        XCTAssertNil(vm.selectedHour)
    }

    func testSelectingADayFromTheListOrChartTogglesIt() throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-20), end: nil)

        vm.selectDay(day(-3))
        XCTAssertEqual(vm.selectedDay, day(-3))
        vm.selectDay(day(-5))
        XCTAssertEqual(vm.selectedDay, day(-5))
        vm.selectDay(day(-5))
        XCTAssertNil(vm.selectedDay)
    }

    func testExportDisabledWhenNoTransactionsAtAll() throws {
        let empty = try makeViewModel(dateType: .single, start: today, end: nil)
        empty.loadData(timeRange: ReportTimeRange(event: empty.event, type: .all, now: Date()))
        XCTAssertTrue(empty.isExportDisabled)

        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)!
        let withSale = try makeViewModel(dateType: .single, start: today, end: nil, sales: [(100, .cash, noon)])
        withSale.loadData(timeRange: ReportTimeRange(event: withSale.event, type: .all, now: Date()))
        XCTAssertFalse(withSale.isExportDisabled)
    }

    func testChangingTheRangeClearsSelections() throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)
        vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .recent7, now: Date()))
        vm.selectHour(10)
        vm.selectedDay = day(-1)

        vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .recent30, now: Date()))

        XCTAssertNil(vm.selectedHour)
        XCTAssertNil(vm.selectedDay)
    }
}
