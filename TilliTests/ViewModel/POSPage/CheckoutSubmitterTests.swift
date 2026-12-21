//
//  CheckoutSubmitterTests.swift
//  TilliTests
//
//  結帳送出（現金與電子支付共用）：日期檢查用補記帳日期（沒有才用現在）、兩種付款扣庫存相同、
//  沒有寫入點時拒絕且什麼都不寫；付款 VM 把結果轉成提示框狀態。
//

import XCTest
import CoreData
@testable import Tilli

final class CheckoutSubmitterTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    private let eventId = UUID()
    private let productId = UUID()
    private let calendar = Calendar.current
    /// 場次當天中午（固定日期：測試不讀系統時間）
    private var eventDay: Date { calendar.date(bySettingHour: 12, minute: 0, second: 0, of: Date(timeIntervalSince1970: 1_700_000_000))! }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        seed(into: container)
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    /// 一個單日場次（今天）、一個庫存 10 的商品
    private func seed(into container: NSPersistentContainer) {
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = eventId
        event.title = "測試場次"
        event.startDate = eventDay
        event.createdAt = eventDay
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue

        let product = CDProductEntity(context: context)
        product.id = productId
        product.eventId = eventId
        product.categoryId = UUID()
        product.name = "大福"
        product.price = 100
        product.stock = 10

        try! context.save()
    }

    private var event: EventModel { .mock(id: eventId, startDate: eventDay, dateType: .single) }

    /// 同一商品兩列（單點 2 個＋另一列 1 個），總計 300
    private func snapshot(occurredAt: Date? = nil) -> PaymentSnapshot {
        PaymentSnapshot(
            items: [
                SummaryItemModel.mock(productId: productId, price: 100, quantity: 2),
                SummaryItemModel.mock(productId: productId, price: 100, quantity: 1)
            ],
            bundleDeductions: [],
            discounts: [],
            total: 300,
            occurredAt: occurredAt
        )
    }

    private func submitter(in container: NSPersistentContainer, ledgerWriter: Bool = true,
                           access: FeatureAccess = .allowAll) -> CheckoutSubmitter {
        CheckoutSubmitter(
            event: event,
            ledgerWriter: ledgerWriter ? LedgerWriter(container: container) : nil,
            productRepository: ProductRepository(container: container),
            access: access
        )
    }

    private func transactions(in container: NSPersistentContainer) -> [TransactionModel] {
        TransactionRepository(container: container).fetchTransactions(forEventId: eventId)
    }

    private func stock(in container: NSPersistentContainer) -> Int {
        ProductRepository(container: container).fetchProducts(forEventId: eventId).first { $0.id == productId }!.stock
    }

    private func salesChanges(in container: NSPersistentContainer) -> [Int] {
        let request: NSFetchRequest<CDInventoryChangeEntity> = CDInventoryChangeEntity.fetchRequest()
        return (try! container.viewContext.fetch(request)).map { Int($0.change) }.sorted()
    }

    // MARK: - 日期

    func testBackdatedCheckoutValidatesOccurredDate() {
        let twoDaysAgo = calendar.date(byAdding: .day, value: -2, to: eventDay)!
        let outcome = submitter(in: container).submit(snapshot: snapshot(occurredAt: twoDaysAgo),
                                                      method: .cash, qrCode: nil, now: eventDay)

        XCTAssertEqual(outcome, .dateRejected(.transactionDateOutsideEvent), "補記帳日期不在場次期間：即使現在在期間內也拒絕")
        XCTAssertTrue(transactions(in: container).isEmpty)
        XCTAssertEqual(stock(in: container), 10)
    }

    func testBackdatedCheckoutInsideEventSavesEvenWhenNowIsAfterIt() {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: eventDay)!
        let outcome = submitter(in: container).submit(snapshot: snapshot(occurredAt: eventDay),
                                                      method: .cash, qrCode: nil, now: tomorrow)

        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(transactions(in: container).first?.occurredAt, eventDay)
        XCTAssertEqual(transactions(in: container).first?.timestamp, tomorrow)
    }

    func testCheckoutWithoutBackdateValidatesNow() {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: eventDay)!
        let outcome = submitter(in: container).submit(snapshot: snapshot(), method: .ePayment, qrCode: nil, now: tomorrow)

        XCTAssertEqual(outcome, .dateRejected(.transactionDateOutsideEvent))
        XCTAssertTrue(transactions(in: container).isEmpty)
    }

    // MARK: - 寫入

    func testCashAndEPaymentProduceSameStockUpdates() {
        let other = TestStore.makeInMemoryContainer()
        seed(into: other)
        let qrCode = QRCodeModel(name: "街口", imageData: nil, sortOrder: 0)

        XCTAssertEqual(submitter(in: container).submit(snapshot: snapshot(), method: .cash, qrCode: nil, now: eventDay), .saved)
        XCTAssertEqual(submitter(in: other).submit(snapshot: snapshot(), method: .ePayment, qrCode: qrCode, now: eventDay), .saved)

        XCTAssertEqual(stock(in: container), 7, "同一商品兩列累加扣除")
        XCTAssertEqual(stock(in: other), stock(in: container))
        XCTAssertEqual(salesChanges(in: other), salesChanges(in: container))
        XCTAssertEqual(salesChanges(in: container), [-2, -1])

        let cash = transactions(in: container).first!
        let ePayment = transactions(in: other).first!
        XCTAssertEqual(cash.paymentMethod, .cash)
        XCTAssertNil(cash.paymentQRCodeId)
        XCTAssertEqual(ePayment.paymentMethod, .ePayment)
        XCTAssertEqual(ePayment.paymentQRCodeName, "街口")
        XCTAssertEqual(cash.totalAmount, 300)
        XCTAssertEqual(ePayment.totalAmount, cash.totalAmount)
        XCTAssertEqual(ePayment.items.map(\.quantity), cash.items.map(\.quantity))
    }

    func testSubmitWithoutLedgerWriterRefusesAndWritesNothing() {
        let outcome = submitter(in: container, ledgerWriter: false)
            .submit(snapshot: snapshot(), method: .cash, qrCode: nil, now: eventDay)

        XCTAssertEqual(outcome, .saveFailed)
        XCTAssertTrue(transactions(in: container).isEmpty)
        XCTAssertTrue(salesChanges(in: container).isEmpty)
        XCTAssertEqual(stock(in: container), 10)
    }

    // MARK: - 會員功能（只有補記帳）

    func testBackfillRejectedWhenNotAllowedAndWritesNothing() {
        let outcome = submitter(in: container, access: .denyAll)
            .submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay)

        XCTAssertEqual(outcome, .membershipRequired(.backfill))
        XCTAssertTrue(transactions(in: container).isEmpty, "不會改用現在時間結帳")
        XCTAssertTrue(salesChanges(in: container).isEmpty)
        XCTAssertEqual(stock(in: container), 10)
    }

    func testBackfillSavedWhenAllowed() {
        let outcome = submitter(in: container)
            .submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay)

        XCTAssertEqual(outcome, .saved)
        XCTAssertEqual(transactions(in: container).first?.occurredAt, eventDay)
    }

    func testRegularCheckoutNeverAsksForMembership() {
        let access = FeatureAccess(isAllowed: { _ in XCTFail("一般結帳不查會員"); return false })
        let outcome = submitter(in: container, access: access)
            .submit(snapshot: snapshot(), method: .ePayment, qrCode: nil, now: eventDay)

        XCTAssertEqual(outcome, .saved)
        XCTAssertNil(transactions(in: container).first?.occurredAt)
        XCTAssertEqual(transactions(in: container).first?.timestamp, eventDay)
    }

    func testBackfillUsesUpThePassOnlyWhenSaved() {
        let recorder = PassUseRecorder()
        let outside = calendar.date(byAdding: .day, value: -2, to: eventDay)!
        _ = submitter(in: container, access: recorder.access())
            .submit(snapshot: snapshot(occurredAt: outside), method: .cash, qrCode: nil, now: eventDay)
        _ = submitter(in: container, ledgerWriter: false, access: recorder.access())
            .submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay)
        // 不合法的類別讓存檔失敗（失敗時一併撤回）
        _ = CDCategoryEntity(context: container.viewContext)
        XCTAssertEqual(submitter(in: container, access: recorder.access())
            .submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay), .saveFailed)
        XCTAssertEqual(recorder.used, [], "日期不合、沒有寫入點、存檔失敗：這一次保留")

        _ = submitter(in: container, access: recorder.access())
            .submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay)
        XCTAssertEqual(recorder.used, [.backfill])
    }

    /// 接上真的會員狀態與通行：看一次廣告只能補記一筆
    @MainActor
    func testOneAdAllowsExactlyOneBackfill() {
        let store = MembershipStore(status: .none, source: FakeSubscriptionSource())
        let passes = AdPassStore()
        passes.grant(.backfill)
        let submitter = submitter(in: container, access: store.access(passes: passes))
        XCTAssertEqual(submitter.submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay), .saved)
        XCTAssertTrue(passes.current.isEmpty)
        XCTAssertNotEqual(submitter.submit(snapshot: snapshot(occurredAt: eventDay), method: .cash, qrCode: nil, now: eventDay), .saved)
        XCTAssertEqual(transactions(in: container).count, 1)
    }

    func testRegularCheckoutKeepsTheBackfillPass() {
        let recorder = PassUseRecorder()
        XCTAssertEqual(submitter(in: container, access: recorder.access())
            .submit(snapshot: snapshot(), method: .cash, qrCode: nil, now: eventDay), .saved)
        XCTAssertEqual(recorder.used, [])
    }

    func testPaymentShowsRequiredFeatureWhenBackfillIsNotAllowed() {
        let viewModel = CashPaymentViewModel(event: event, snapshot: snapshot(occurredAt: eventDay))
        viewModel.now = { self.eventDay }
        viewModel.updateDataManagers(ledgerWriter: LedgerWriter(container: container),
                                     productRepository: ProductRepository(container: container), access: .denyAll)

        XCTAssertFalse(viewModel.performCheckout())
        XCTAssertEqual(viewModel.alerts.requiredFeature, .backfill)
        XCTAssertFalse(viewModel.alerts.showCheckoutFailed)
        XCTAssertFalse(viewModel.alerts.showDateWarning)
    }

    // MARK: - 付款 VM

    func testCashPaymentWithoutLedgerWriterShowsCheckoutFailedAndWritesNothing() {
        let viewModel = CashPaymentViewModel(event: event, snapshot: snapshot())
        viewModel.now = { self.eventDay }

        XCTAssertFalse(viewModel.performCheckout())
        XCTAssertTrue(viewModel.alerts.showCheckoutFailed)
        XCTAssertFalse(viewModel.alerts.showDateWarning)
        XCTAssertTrue(transactions(in: container).isEmpty)
        XCTAssertEqual(stock(in: container), 10)
    }

    func testEPaymentWithoutLedgerWriterShowsCheckoutFailedAndWritesNothing() {
        let viewModel = EPaymentViewModel(event: event, snapshot: snapshot())
        viewModel.now = { self.eventDay }
        let defaults = UserDefaults(suiteName: "CheckoutSubmitterTests")!
        defaults.removePersistentDomain(forName: "CheckoutSubmitterTests")
        let qrCode = QRCodeModel(name: "街口", imageData: nil, sortOrder: 0)

        XCTAssertFalse(viewModel.performCheckout(paymentQRCode: qrCode, defaults: defaults))
        XCTAssertTrue(viewModel.alerts.showCheckoutFailed)
        XCTAssertFalse(viewModel.alerts.showDateWarning)
        XCTAssertTrue(transactions(in: container).isEmpty)
        XCTAssertNil(PaymentQRCodePreference.lastUsedId(eventId: eventId, defaults: defaults), "沒寫入就不記上次用的收款碼")
    }

    func testCashPaymentSavesThroughSubmitter() {
        let viewModel = CashPaymentViewModel(event: event, snapshot: snapshot())
        viewModel.now = { self.eventDay }
        viewModel.updateDataManagers(ledgerWriter: LedgerWriter(container: container),
                                     productRepository: ProductRepository(container: container), access: .allowAll)

        XCTAssertTrue(viewModel.performCheckout())
        XCTAssertFalse(viewModel.alerts.showCheckoutFailed)
        XCTAssertEqual(transactions(in: container).count, 1)
        XCTAssertEqual(stock(in: container), 7)
    }

    func testPaymentOutsideEventDateShowsDateWarningAndWritesNothing() {
        let viewModel = CashPaymentViewModel(event: event, snapshot: snapshot())
        viewModel.now = { self.calendar.date(byAdding: .day, value: 1, to: self.eventDay)! }
        viewModel.updateDataManagers(ledgerWriter: LedgerWriter(container: container),
                                     productRepository: ProductRepository(container: container), access: .allowAll)

        XCTAssertFalse(viewModel.performCheckout())
        XCTAssertTrue(viewModel.alerts.showDateWarning)
        XCTAssertEqual(viewModel.alerts.dateWarningMessage,
                       EventDateViolation.transactionDateOutsideEvent.message(for: event))
        XCTAssertFalse(viewModel.alerts.showCheckoutFailed)
        XCTAssertTrue(transactions(in: container).isEmpty)
    }
}
