//
//  AddFormLoadTests.swift
//  TilliTests
//
//  場次表單、商品表單：載入只做一次（`updateDataManagers` 重複呼叫不重查），
//  日期驗證讀載入時存下的交易日期範圍、不查資料庫。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class AddFormLoadTests: XCTestCase {

    /// 數 `fetchTransactions(forEventId:)` 被呼叫幾次
    private final class CountingTransactionRepository: TransactionRepository {
        var fetchCount = 0
        override func fetchTransactions(forEventId eventId: UUID) -> [TransactionModel] {
            fetchCount += 1
            return super.fetchTransactions(forEventId: eventId)
        }
    }

    private var container: NSPersistentContainer!
    private var event: EventModel!
    private let eventDate = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        let entity = CDEventEntity(context: container.viewContext)
        entity.id = UUID()
        entity.title = "測試場次"
        entity.startDate = eventDate
        entity.createdAt = eventDate
        entity.currency = "TWD"
        entity.dateType = EventDateType.single.rawValue
        try? container.viewContext.save()
        event = entity.toModel()
    }

    override func tearDown() {
        event = nil
        container = nil
        super.tearDown()
    }

    private func addTransaction(at date: Date) {
        let transaction = CDTransactionEntity(context: container.viewContext)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = 100
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = date
        transaction.items = []
        try? container.viewContext.save()
    }

    private func makeEventViewModel(_ transactions: TransactionRepository) -> AddEventViewModel {
        let viewModel = AddEventViewModel(eventToEdit: event)
        viewModel.updateDataManagers(transactionDataManager: transactions,
                                     productRepository: ProductRepository(container: container),
                                     bundleRepository: BundleRepository(container: container))
        return viewModel
    }

    func testUpdateDataManagersIsIdempotent() {
        let transactions = CountingTransactionRepository(container: container)
        let viewModel = makeEventViewModel(transactions)
        let afterFirst = transactions.fetchCount

        viewModel.updateDataManagers(transactionDataManager: transactions,
                                     productRepository: ProductRepository(container: container),
                                     bundleRepository: BundleRepository(container: container))

        XCTAssertEqual(afterFirst, 1)
        XCTAssertEqual(transactions.fetchCount, 1)
        XCTAssertEqual(viewModel.loadCount, 1)
    }

    func testProductFormUpdateDataManagersIsIdempotent() {
        let transactions = CountingTransactionRepository(container: container)
        let viewModel = AddNewProductViewModel(event: event, categories: [])

        viewModel.updateDataManagers(transactionDataManager: transactions)
        viewModel.updateDataManagers(transactionDataManager: transactions)

        XCTAssertEqual(transactions.fetchCount, 1)
    }

    func testValidateDatesDoesNotFetchTransactions() {
        let transactions = CountingTransactionRepository(container: container)
        let viewModel = makeEventViewModel(transactions)
        let afterLoad = transactions.fetchCount

        _ = viewModel.validateDates()
        _ = viewModel.dateViolation
        _ = viewModel.validateDates()

        XCTAssertEqual(afterLoad, 1)
        XCTAssertEqual(transactions.fetchCount, 1)
    }

    func testTransactionDateRangeReloadsOnLoad() {
        let transactions = TransactionRepository(container: container)
        let viewModel = makeEventViewModel(transactions)
        XCTAssertNil(viewModel.transactionDateRange)

        let later = eventDate.addingTimeInterval(3 * 86_400)
        addTransaction(at: later)
        XCTAssertNil(viewModel.transactionDateRange, "沒有重新載入前維持舊值")
        viewModel.load()

        XCTAssertEqual(viewModel.transactionDateRange, later...later)
        XCTAssertNotNil(viewModel.dateViolation, "交易晚於場次日期：單日場次不能把日期改到交易之前")
    }

    func testLoadPublishesChangesSoTheViewRedraws() {
        let viewModel = AddEventViewModel(eventToEdit: event)
        var fired = 0
        let cancellable = viewModel.objectWillChange.sink { fired += 1 }

        viewModel.updateDataManagers(transactionDataManager: TransactionRepository(container: container),
                                     productRepository: ProductRepository(container: container),
                                     bundleRepository: BundleRepository(container: container))

        XCTAssertGreaterThan(fired, 0)
        cancellable.cancel()

        let productViewModel = AddNewProductViewModel(event: event, categories: [])
        var productFired = 0
        let productCancellable = productViewModel.objectWillChange.sink { productFired += 1 }
        productViewModel.updateDataManagers(transactionDataManager: TransactionRepository(container: container))
        XCTAssertGreaterThan(productFired, 0)
        productCancellable.cancel()
    }
}
