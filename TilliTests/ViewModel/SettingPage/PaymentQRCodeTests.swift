//
//  PaymentQRCodeTests.swift
//  TilliTests
//
//  多個付款碼：新增、排序、軟刪除、場次上次用的（UserDefaults，沒有紀錄用排序第一個）、結帳快照。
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
        ["A", "B", "C"].compactMap { repository.add(name: $0, imageData: Data([1]), now: now) }
    }

    func testAddReorderAndListOrder() {
        let codes = addThree()
        XCTAssertEqual(repository.qrCodes.map(\.name), ["A", "B", "C"])
        XCTAssertTrue(repository.reorder([codes[1].id, codes[0].id, codes[2].id]))
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "A", "C"])
        repository.load()
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "A", "C"])
    }

    func testDeleteSoftDeletesAndClearsImage() throws {
        let codes = addThree()
        XCTAssertTrue(repository.delete(codes[0].id, now: now))
        XCTAssertEqual(repository.qrCodes.map(\.name), ["B", "C"])
        let all = try container.viewContext.fetch(CDQRCodeEntity.fetchRequest() as NSFetchRequest<CDQRCodeEntity>)
        let deleted = try XCTUnwrap(all.first { $0.id == codes[0].id })
        XCTAssertEqual(deleted.deletedAt, now)
        XCTAssertNil(deleted.imageData)
    }

    func testUpdateChangesNameAndImage() throws {
        var code = try XCTUnwrap(repository.add(name: "A", imageData: Data([1]), now: now))
        code.name = "街口"
        code.imageData = Data([2])
        XCTAssertTrue(repository.update(code))
        XCTAssertEqual(repository.qrCodes.first?.name, "街口")
        XCTAssertEqual(repository.qrCodes.first?.imageData, Data([2]))
    }

    func testResolveUsesLastUsedForEventElseFirstInOrder() {
        let codes = addThree()
        let event = UUID()
        let other = UUID()
        func resolved(_ id: UUID) -> String? {
            PaymentQRCodePreference.resolve(codes: codes, eventId: id, defaults: defaults)?.name
        }
        XCTAssertEqual(resolved(event), "A", "沒有紀錄 → 排序第一個")
        PaymentQRCodePreference.setLastUsed(codes[2].id, eventId: event, defaults: defaults)
        XCTAssertEqual(resolved(event), "C")
        XCTAssertEqual(resolved(other), "A", "別的場次沒有紀錄 → 排序第一個")
    }

    func testResolveFallsBackToFirstWhenLastUsedDeleted() {
        let codes = addThree()
        let event = UUID()
        PaymentQRCodePreference.setLastUsed(codes[2].id, eventId: event, defaults: defaults)
        let remaining = [codes[0], codes[1]]
        XCTAssertEqual(PaymentQRCodePreference.resolve(codes: remaining, eventId: event, defaults: defaults)?.name, "A")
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

    func testEPaymentCheckoutSnapshotsQRCode() throws {
        let a = try XCTUnwrap(repository.add(name: "街口", imageData: nil, now: now))
        let result = record(method: .ePayment, qr: a)
        XCTAssertEqual(result.transaction.paymentQRCodeId, a.id)
        XCTAssertEqual(result.transaction.paymentQRCodeName, "街口")
    }

    func testCashCheckoutHasNoQRCodeSnapshot() throws {
        let a = try XCTUnwrap(repository.add(name: "街口", imageData: nil, now: now))
        let result = record(method: .cash, qr: a)
        XCTAssertNil(result.transaction.paymentQRCodeId)
        XCTAssertNil(result.transaction.paymentQRCodeName)
    }

    func testRenamingQRCodeKeepsOldTransactionName() throws {
        var a = try XCTUnwrap(repository.add(name: "街口", imageData: nil, now: now))
        let result = record(method: .ePayment, qr: a)
        a.name = "Line Pay"
        XCTAssertTrue(repository.update(a))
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
        try context.save()

        let codes = addThree()
        var mockEvent = EventModel.mock()
        mockEvent.id = event.id
        let snapshot = PaymentSnapshot(items: [SummaryItemModel.mock(quantity: 1)], bundleDeductions: [],
                                       discounts: [], total: 100, occurredAt: nil)
        let viewModel = EPaymentViewModel(event: mockEvent, snapshot: snapshot)
        viewModel.updateDataManagers(ledgerWriter: LedgerWriter(container: container),
                                     productRepository: ProductRepository(container: container),
                                     qrCodeRepository: repository, access: .allowAll)
        XCTAssertTrue(viewModel.performCheckout(paymentQRCode: codes[1], defaults: defaults))
        context.refresh(event, mergeChanges: false)
        XCTAssertEqual(PaymentQRCodePreference.lastUsedId(eventId: event.id, defaults: defaults), codes[1].id)
    }

    // MARK: - QRCodeEditViewModel

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testEditCanSaveRequiresImageAndNonBlankName() {
        let vm = QRCodeEditViewModel(code: nil)
        vm.updateDataManagers(qrCodeRepository: repository)
        vm.name = "街口"
        XCTAssertFalse(vm.canSave)            // 沒圖片
        vm.selectedImage = image()
        XCTAssertTrue(vm.canSave)
        vm.name = "   "
        XCTAssertFalse(vm.canSave)
        vm.name = "\u{3000}\u{3000}"          // 全形空白
        XCTAssertFalse(vm.canSave)
        XCTAssertFalse(vm.save())
        XCTAssertTrue(repository.qrCodes.isEmpty)
    }

    func testEditSaveAddsNewCode() {
        let vm = QRCodeEditViewModel(code: nil)
        vm.updateDataManagers(qrCodeRepository: repository)
        vm.name = " 街口 "
        vm.selectedImage = image()
        XCTAssertTrue(vm.save())
        XCTAssertEqual(repository.qrCodes.map(\.name), ["街口"])
        XCTAssertNotNil(repository.qrCodes.first?.imageData)
    }

    func testEditSaveUpdatesExistingCodeWithoutNewImage() throws {
        let existing = try XCTUnwrap(repository.add(name: "A", imageData: Data([1]), now: now))
        let vm = QRCodeEditViewModel(code: existing)
        vm.updateDataManagers(qrCodeRepository: repository)
        XCTAssertTrue(vm.canSave)             // 沿用原圖
        vm.name = "Line Pay"
        XCTAssertTrue(vm.save())
        XCTAssertEqual(repository.qrCodes.count, 1)
        XCTAssertEqual(repository.qrCodes.first?.name, "Line Pay")
        XCTAssertEqual(repository.qrCodes.first?.imageData, Data([1]))
    }

    /// 新增時存檔失敗（`add` 回傳 nil）
    private final class FailingAddRepository: QRCodeRepository {
        override func add(name: String, imageData: Data?, now: Date = Date()) -> QRCodeModel? { nil }
    }

    func testEditSaveReturnsFalseWhenAddingFails() {
        let vm = QRCodeEditViewModel(code: nil)
        vm.updateDataManagers(qrCodeRepository: FailingAddRepository(container: container))
        vm.name = "街口"
        vm.selectedImage = image()

        XCTAssertFalse(vm.save(), "存檔失敗時編輯頁不關")
        XCTAssertTrue(vm.showingSaveFailed, "顯示「無法儲存」")
        XCTAssertEqual(vm.name, "街口", "填的內容不動")
    }

    func testEditSaveReturnsFalseWhenTheCodeCannotBeUpdated() throws {
        let existing = try XCTUnwrap(repository.add(name: "A", imageData: Data([1]), now: now))
        XCTAssertTrue(repository.delete(existing.id, now: now))
        let vm = QRCodeEditViewModel(code: existing)
        vm.updateDataManagers(qrCodeRepository: repository)
        vm.name = "Line Pay"

        XCTAssertFalse(vm.save(), "找不到要改的收款碼時編輯頁不關")
        XCTAssertTrue(vm.showingSaveFailed)
    }
}
