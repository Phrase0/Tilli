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
    /// 固定的「現在」：測試不讀系統時間
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
    private lazy var today = calendar.startOfDay(for: fixedNow)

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
        let viewModel = SalesAnalyticsViewModel(dataSource: dataSource)
        let now = fixedNow
        viewModel.now = { now }
        return viewModel
    }

    func testMonthToggleAppearsOnlyAfterSixtyDays() async throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)

        var sixty = ReportTimeRange(event: vm.event, type: .custom, now: fixedNow)
        sixty.customStart = day(-59); sixty.customEnd = day(0)
        await vm.loadData(timeRange: sixty)
        XCTAssertFalse(vm.showsMonthToggle)

        var sixtyOne = ReportTimeRange(event: vm.event, type: .custom, now: fixedNow)
        sixtyOne.customStart = day(-60); sixtyOne.customEnd = day(0)
        await vm.loadData(timeRange: sixtyOne)
        XCTAssertTrue(vm.showsMonthToggle)
    }

    func testMonthlyModeOnlyAppliesWhenToggleIsShown() async throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)
        vm.trendMode = .monthly

        var short = ReportTimeRange(event: vm.event, type: .custom, now: fixedNow)
        short.customStart = day(-10); short.customEnd = day(0)
        await vm.loadData(timeRange: short)
        XCTAssertFalse(vm.isMonthly, "60 天內沒有每月檢視，就算之前選了每月")

        var long = ReportTimeRange(event: vm.event, type: .custom, now: fixedNow)
        long.customStart = day(-70); long.customEnd = day(0)
        await vm.loadData(timeRange: long)
        XCTAssertTrue(vm.isMonthly)
    }

    func testPaymentPercentagesFollowMetricAndSumToHundred() async throws {
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)!
        let vm = try makeViewModel(dateType: .single, start: today, end: nil, sales: [
            (100, .cash, noon), (200, .cash, noon), (100, .ePayment, noon)
        ])
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: fixedNow))

        XCTAssertEqual(vm.paymentGroups.map(\.method), [.cash, .ePayment])
        XCTAssertEqual(vm.paymentPercentages(), [75, 25])

        vm.paymentMetric = .count
        XCTAssertEqual(vm.paymentPercentages(), [67, 33])
        XCTAssertEqual(vm.paymentPercentages().reduce(0, +), 100)
    }

    func testDailyRevenueHiddenForSingleDayEventAndShownForMultiDay() async throws {
        let single = try makeViewModel(dateType: .single, start: today, end: nil)
        await single.loadData(timeRange: ReportTimeRange(event: single.event, type: .all, now: fixedNow))
        XCTAssertFalse(single.showsDailyRevenue)

        let multi = try makeViewModel(dateType: .multi, start: day(-2), end: today)
        await multi.loadData(timeRange: ReportTimeRange(event: multi.event, type: .all, now: fixedNow))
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

    func testExportDisabledWhenNoTransactionsAtAll() async throws {
        let empty = try makeViewModel(dateType: .single, start: today, end: nil)
        await empty.loadData(timeRange: ReportTimeRange(event: empty.event, type: .all, now: fixedNow))
        XCTAssertTrue(empty.isExportDisabled)

        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: today)!
        let withSale = try makeViewModel(dateType: .single, start: today, end: nil, sales: [(100, .cash, noon)])
        await withSale.loadData(timeRange: ReportTimeRange(event: withSale.event, type: .all, now: fixedNow))
        XCTAssertFalse(withSale.isExportDisabled)
    }

    func testChangingTheRangeClearsSelections() async throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-300), end: nil)
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .recent7, now: fixedNow))
        vm.selectHour(10)
        vm.selectedDay = day(-1)

        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .recent30, now: fixedNow))

        XCTAssertNil(vm.selectedHour)
        XCTAssertNil(vm.selectedDay)
    }

    // MARK: - 畫面用的衍生數值

    private func at(_ hour: Int, _ dayOffset: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day(dayOffset))!
    }

    func testHourRowsFillGapsWithZero() async throws {
        let vm = try makeViewModel(dateType: .single, start: today, end: nil, sales: [
            (100, .cash, at(10)), (50, .cash, at(13))
        ])
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: fixedNow))

        XCTAssertEqual(vm.hourChartRows.map(\.hour), [10, 11, 12, 13])
        XCTAssertEqual(vm.hourChartRows.map(\.count), [1, 0, 0, 1])
        XCTAssertEqual(vm.hourChartRows.map(\.amount), [100, 0, 0, 50])
    }

    func testHourRowsAreEmptyWithoutSales() async throws {
        let vm = try makeViewModel(dateType: .single, start: today, end: nil)
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: fixedNow))

        XCTAssertTrue(vm.hourChartRows.isEmpty)
    }

    func testPaymentBarFractionsFollowTheChosenMetric() async throws {
        let vm = try makeViewModel(dateType: .single, start: today, end: nil, sales: [
            (100, .cash, at(12)), (200, .cash, at(12)), (100, .ePayment, at(12))
        ])
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: fixedNow))

        XCTAssertEqual(vm.paymentBarFractions(), [0.75, 0.25])
        vm.paymentMetric = .count
        let byCount = vm.paymentBarFractions()
        XCTAssertEqual(byCount[0], 2.0 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(byCount[1], 1.0 / 3.0, accuracy: 0.0001)
    }

    func testDailyBarFractionIsRelativeToTheBestDay() async throws {
        let vm = try makeViewModel(dateType: .multi, start: day(-2), end: today, sales: [
            (400, .cash, at(12, -2)), (100, .cash, at(12, -1))
        ])
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .all, now: fixedNow))
        let report = try XCTUnwrap(vm.report)
        let best = try XCTUnwrap(report.daily.first { $0.date == day(-2) })
        let other = try XCTUnwrap(report.daily.first { $0.date == day(-1) })

        XCTAssertEqual(vm.dailyBarFraction(for: best), 1)
        XCTAssertEqual(vm.dailyBarFraction(for: other), 0.25)
        let month = try XCTUnwrap(report.monthly.first)
        XCTAssertEqual(vm.monthlyBarFraction(for: month), 1)
    }

    func testOpenDaysListOnlyDaysWithSalesNewestFirst() async throws {
        let vm = try makeViewModel(dateType: .permanent, start: day(-20), end: nil, sales: [
            (100, .cash, at(12, -10)), (100, .cash, at(13, -10)), (100, .cash, at(12, -3))
        ])
        await vm.loadData(timeRange: ReportTimeRange(event: vm.event, type: .recent30, now: fixedNow))

        XCTAssertEqual(vm.openDaysNewestFirst.map(\.date), [day(-3), day(-10)])
        XCTAssertEqual(vm.openDayCount, 2)
    }

    func testPeakDaysTotalOnlyWhenTheRangeIsLongerThanOneDay() async throws {
        let single = try makeViewModel(dateType: .single, start: today, end: nil, sales: [(100, .cash, at(12))])
        await single.loadData(timeRange: ReportTimeRange(event: single.event, type: .all, now: fixedNow))
        XCTAssertNil(single.peakDaysTotal)

        let multi = try makeViewModel(dateType: .multi, start: day(-2), end: today, sales: [(100, .cash, at(12))])
        await multi.loadData(timeRange: ReportTimeRange(event: multi.event, type: .all, now: fixedNow))
        XCTAssertEqual(multi.peakDaysTotal, 3)
    }
}
