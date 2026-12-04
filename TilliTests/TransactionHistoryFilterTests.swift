//
//  TransactionHistoryFilterTests.swift
//  TilliTests
//
//  交易明細分頁：篩選可選到單一收款碼（改名前後合併）與已作廢、日期標題在篩選已作廢時
//  顯示作廢筆數與金額、卡片付款標籤寫收款碼名稱。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class TransactionHistoryFilterTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventId: UUID!
    private var qrRepository: QRCodeRepository!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
        qrRepository = QRCodeRepository(container: container)
        let event = CDEventEntity(context: context)
        eventId = UUID()
        event.id = eventId
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        try context.save()
    }

    override func tearDown() async throws {
        qrRepository = nil
        container = nil
        try await super.tearDown()
    }

    @discardableResult
    private func add(_ amount: Decimal, method: PaymentMethod = .cash, qr: (UUID, String)? = nil, voided: Bool = false, daysAgo: Int = 0) throws -> UUID {
        let event = try XCTUnwrap(try context.fetch(CDEventEntity.fetchRequest()).first)
        let entity = CDTransactionEntity(context: context)
        entity.id = UUID()
        entity.eventId = eventId
        entity.eventTitle = "測試場次"
        entity.currency = "TWD"
        entity.totalAmount = NSDecimalNumber(decimal: amount)
        entity.paymentMethod = method.rawValue
        entity.paymentQRCodeId = qr?.0
        entity.paymentQRCodeName = qr?.1
        entity.timestamp = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
        entity.items = []
        entity.eventId = event.id
        if voided {
            let void = CDTransactionVoidEntity(context: context)
            void.id = UUID()
            void.transactionId = entity.id
            void.eventId = eventId
            void.voidedAt = Date()
            void.reason = VoidReason.other.rawValue
            void.restocked = false
        }
        try context.save()
        return entity.id
    }

    private func loadedViewModel() -> TransactionHistoryViewModel {
        let event = EventRepository(container: container).fetchEvent(by: eventId)!
        let dataSource = EventDataSource(event: event)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container),
            qrCodeRepository: qrRepository
        )
        let viewModel = TransactionHistoryViewModel(dataSource: dataSource)
        viewModel.loadData()
        return viewModel
    }

    func testOnlyTheNewestDayIsExpandedByDefault() throws {
        try add(10, daysAgo: 0)
        try add(10, daysAgo: 1)
        try add(10, daysAgo: 2)
        let vm = loadedViewModel()

        XCTAssertEqual(vm.filteredGroupedTransactions.count, 3)
        XCTAssertEqual(vm.expandedDailyGroupIds, [vm.filteredGroupedTransactions[0].date])
        vm.toggleDailyGroupExpansion(vm.filteredGroupedTransactions[2].date)
        XCTAssertEqual(vm.expandedDailyGroupIds.count, 2)
    }

    func testDefaultExpansionFollowsTheFirstDayShownUnderSortAndFilter() throws {
        try add(10, daysAgo: 0)
        try add(20, voided: true, daysAgo: 2)
        let vm = loadedViewModel()

        vm.sortAscending = true   // 舊→新：第一個顯示的是最舊那天
        XCTAssertEqual(vm.expandedDailyGroupIds, [vm.filteredGroupedTransactions[0].date])
        XCTAssertEqual(vm.filteredGroupedTransactions[0].transactions.first?.totalAmount, 20)

        vm.sortAscending = false
        vm.filter = .voided   // 最新那天沒有作廢交易，展開的是有作廢的那天
        XCTAssertEqual(vm.filteredGroupedTransactions.count, 1)
        XCTAssertEqual(vm.expandedDailyGroupIds, [vm.filteredGroupedTransactions[0].date])
    }

    func testReloadKeepsTheDaysTheUserExpanded() throws {
        try add(10, daysAgo: 0)
        try add(20, daysAgo: 3)
        let vm = loadedViewModel()
        let older = vm.filteredGroupedTransactions[1].date
        vm.toggleDailyGroupExpansion(older)

        vm.loadData()   // 例如在舊日期的交易作廢後返回

        XCTAssertTrue(vm.isDailyGroupExpanded(older))
        XCTAssertEqual(vm.expandedDailyGroupIds.count, 2)
    }

    func testDerivedListsFollowFilterAndSortChanges() throws {
        try add(100)
        try add(300, method: .ePayment)
        let vm = loadedViewModel()
        XCTAssertEqual(vm.sortedFlatTransactions.map(\.totalAmount), [300, 100])
        XCTAssertEqual(vm.filteredGroupedTransactions.count, 1)

        vm.filter = .cash
        XCTAssertEqual(vm.sortedFlatTransactions.map(\.totalAmount), [100])
        vm.filter = .all
        vm.sortAscending = true
        XCTAssertEqual(vm.sortedFlatTransactions.map(\.totalAmount), [100, 300])
    }

    func testFilterByQRCodeMergesRenamedCodes() throws {
        let jko = try XCTUnwrap(qrRepository.add(name: "街口支付", imageData: Data([1])))
        try add(100, method: .ePayment, qr: (jko.id, "街口"))
        try add(70, method: .ePayment, qr: (jko.id, "街口支付"))
        try add(50)

        let vm = loadedViewModel()
        let qrOptions = vm.filterOptions.filter { if case .qrCode = $0.filter { return true } else { return false } }

        XCTAssertEqual(qrOptions.map(\.title), ["街口支付"])
        vm.filter = .qrCode(jko.id)
        XCTAssertEqual(vm.filteredTransactions.count, 2)
    }

    func testFilterOptionsListOnlyQRCodesUsedInEvent() throws {
        let line = try XCTUnwrap(qrRepository.add(name: "LINE Pay", imageData: Data([1])))
        _ = qrRepository.add(name: "街口支付", imageData: Data([1]))
        _ = qrRepository.add(name: "悠遊付", imageData: Data([1]))
        try add(100, method: .ePayment, qr: (line.id, "LINE Pay"))

        let vm = loadedViewModel()

        XCTAssertEqual(vm.filterOptions.map(\.title),
                       [String.localized("transactionFilterAll"), String.localized("transactionFilterCash"),
                        String.localized("transactionFilterEPayment"), "LINE Pay", String.localized("transactionFilterVoided")])
    }

    func testVoidedFilterShowsOnlyVoided() throws {
        let keptId = try add(100)
        let voidedId = try add(200, voided: true)

        let vm = loadedViewModel()
        XCTAssertEqual(Set(vm.filteredTransactions.map(\.id)), [keptId, voidedId], "其他篩選仍列出作廢交易（變淡）")

        vm.filter = .voided
        XCTAssertEqual(vm.filteredTransactions.map(\.id), [voidedId])
        XCTAssertTrue(vm.hasActiveFilter)
    }

    func testVoidedFilterDayHeaderShowsVoidCountAndAmount() throws {
        try add(100)
        try add(200, voided: true)
        try add(50, voided: true)

        let vm = loadedViewModel()
        vm.filter = .voided
        let group = try XCTUnwrap(vm.filteredGroupedTransactions.first)

        XCTAssertEqual(vm.headerAmount(for: group), 250)
        XCTAssertEqual(vm.headerCountText(for: group), String.localized("transactionDailyVoidedCount \(2)"))
    }

    func testOtherFiltersDayHeaderCountsEffectiveOnly() throws {
        try add(100)
        try add(200, voided: true)

        let vm = loadedViewModel()
        let group = try XCTUnwrap(vm.filteredGroupedTransactions.first)

        XCTAssertEqual(vm.headerAmount(for: group), 100)
        XCTAssertEqual(vm.headerCountText(for: group), String.localized("transactionDailyCount \(1)"))
    }

    func testCardPaymentLabelUsesQRCodeNameSnapshot() throws {
        let line = try XCTUnwrap(qrRepository.add(name: "LINE Pay", imageData: Data([1])))
        let cashId = try add(100)
        let lineId = try add(100, method: .ePayment, qr: (line.id, "LINE Pay 舊名"))
        let bareId = try add(100, method: .ePayment)

        let vm = loadedViewModel()
        func label(_ id: UUID) -> String { vm.paymentLabel(for: vm.transactions.first { $0.id == id }!) }

        XCTAssertEqual(label(cashId), String.localized("transactionPaymentCash"))
        XCTAssertEqual(label(lineId), "LINE Pay 舊名", "卡片寫交易當下的收款碼名稱")
        XCTAssertEqual(label(bareId), String.localized("transactionPaymentEPayment"))
    }
}
