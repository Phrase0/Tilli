//
//  PaymentQRCodeTests.swift
//  TilliTests
//
//  多個付款碼：新增、排序、軟刪除、這台預設與場次上次用的（UserDefaults）、結帳快照。
//

import XCTest
import CoreData
@testable import Tilli

final class PaymentQRCodeTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var repository: QRCodeRepository!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        repository = QRCodeRepository(container: container)
        suiteName = "PaymentQRCodeTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        repository = nil
        container = nil
        super.tearDown()
    }

    private func addThree() -> [QRCodeModel] {
        ["A", "B", "C"].map { repository.add(name: $0, imageData: Data([1]), now: now) }
    }

    func testAddReorderAndListOrder() {
        let codes = addThree()
        XCTAssertEqual(repository.qrCodes.map(\.name), ["A", "B", "C"])
        repository.reorder([codes[1].id, codes[0].id, codes[2].id])
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "A", "C"])
        repository.load()
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "A", "C"])
    }

    func testDeleteSoftDeletesAndClearsImage() throws {
        let codes = addThree()
        repository.delete(codes[0].id, now: now)
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "C"])
        let all = try container.viewContext.fetch(CDQRCodeEntity.fetchRequest() as NSFetchRequest<CDQRCodeEntity>)
        let deleted = try XCTUnwrap(all.first { $0.id == codes[0].id })
        XCTAssertEqual(deleted.deletedAt, now)
        XCTAssertNil(deleted.imageData)
    }

    func testUpdateChangesNameAndImage() {
        var code = repository.add(name: "A", imageData: Data([1]), now: now)
        code.name = "街口"
        code.imageData = Data([2])
        repository.update(code, now: now.addingTimeInterval(5))
        XCTAssertEqual(repository.qrCodes.first?.name, "街口")
        XCTAssertEqual(repository.qrCodes.first?.imageData, Data([2]))
        XCTAssertEqual(repository.qrCodes.first?.updatedAt, now.addingTimeInterval(5))
    }

    func testDefaultStoredInUserDefaultsNotCoreData() throws {
        let codes = addThree()
        PaymentQRCodePreference.setDefault(codes[1].id, defaults: defaults)
        XCTAssertEqual(PaymentQRCodePreference.defaultId(defaults: defaults), codes[1].id)
        // 設預設不改任何付款碼資料
        let entities = try container.viewContext.fetch(CDQRCodeEntity.fetchRequest() as NSFetchRequest<CDQRCodeEntity>)
        XCTAssertTrue(entities.allSatisfy { $0.updatedAt == now })
        XCTAssertFalse(container.viewContext.hasChanges)
        PaymentQRCodePreference.setDefault(nil, defaults: defaults)
        XCTAssertNil(PaymentQRCodePreference.defaultId(defaults: defaults))
    }

    func testResolveOrder() {
        let codes = addThree()
        let event = UUID()
        let other = UUID()
        func resolved(_ id: UUID) -> String? {
            PaymentQRCodePreference.resolve(codes: codes, eventId: id, defaults: defaults)?.name
        }
        XCTAssertEqual(resolved(event), "A")
        PaymentQRCodePreference.setDefault(codes[1].id, defaults: defaults)
        XCTAssertEqual(resolved(event), "B")
        PaymentQRCodePreference.setLastUsed(codes[2].id, eventId: event, defaults: defaults)
        XCTAssertEqual(resolved(event), "C")
        XCTAssertEqual(resolved(other), "B")
    }

    func testResolveFallsBackWhenLastUsedDeleted() {
        let codes = addThree()
        let event = UUID()
        PaymentQRCodePreference.setDefault(codes[1].id, defaults: defaults)
        PaymentQRCodePreference.setLastUsed(codes[2].id, eventId: event, defaults: defaults)
        let remaining = [codes[0], codes[1]]
        XCTAssertEqual(PaymentQRCodePreference.resolve(codes: remaining, eventId: event, defaults: defaults)?.name, "B")
    }

    func testResolveFallsBackWhenDefaultDeleted() {
        let codes = addThree()
        PaymentQRCodePreference.setDefault(codes[2].id, defaults: defaults)
        let remaining = [codes[0], codes[1]]
        XCTAssertEqual(PaymentQRCodePreference.resolve(codes: remaining, eventId: UUID(), defaults: defaults)?.name, "A")
    }

    func testResolveReturnsNilWhenNoCodes() {
        XCTAssertNil(PaymentQRCodePreference.resolve(codes: [], eventId: UUID(), defaults: defaults))
    }

    // MARK: - 結帳快照

    private func record(method: PaymentMethod, qr: QRCodeModel?) -> CheckoutRecorder.Record {
        CheckoutRecorder.makeRecord(
            event: .mock(),
            items: [SummaryItemModel.mock(quantity: 1)],
            bundleDeductions: [],
            appliedDiscounts: [],
            totalAmount: 100,
            paymentMethod: method,
            occurredAt: nil,
            paymentQRCode: qr,
            now: now
        )
    }

    func testEPaymentCheckoutSnapshotsQRCode() {
        let a = repository.add(name: "街口", imageData: nil, now: now)
        let result = record(method: .ePayment, qr: a)
        XCTAssertEqual(result.transaction.paymentQRCodeId, a.id)
        XCTAssertEqual(result.transaction.paymentQRCodeName, "街口")
    }

    func testCashCheckoutHasNoQRCodeSnapshot() {
        let a = repository.add(name: "街口", imageData: nil, now: now)
        let result = record(method: .cash, qr: a)
        XCTAssertNil(result.transaction.paymentQRCodeId)
        XCTAssertNil(result.transaction.paymentQRCodeName)
    }

    func testRenamingQRCodeKeepsOldTransactionName() {
        var a = repository.add(name: "街口", imageData: nil, now: now)
        let result = record(method: .ePayment, qr: a)
        a.name = "Line Pay"
        repository.update(a, now: now)
        XCTAssertEqual(result.transaction.paymentQRCodeName, "街口")
    }

    func testCheckoutDoesNotTouchEventUpdatedAt() throws {
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        event.updatedAt = now
        try context.save()

        let code = repository.add(name: "街口", imageData: nil, now: now)
        var mockEvent = EventModel.mock()
        mockEvent.id = event.id
        let checkout = CheckoutRecorder.makeRecord(
            event: mockEvent, items: [SummaryItemModel.mock(quantity: 1)], bundleDeductions: [],
            appliedDiscounts: [], totalAmount: 100, paymentMethod: .ePayment, occurredAt: nil,
            paymentQRCode: code, now: now
        )
        let events = EventRepository(container: container)
        XCTAssertTrue(events.recordCheckout(checkout, stockUpdates: [:]))
        PaymentQRCodePreference.setLastUsed(code.id, eventId: event.id, defaults: defaults)
        context.refresh(event, mergeChanges: false)
        XCTAssertEqual(event.updatedAt, now)
    }
}
