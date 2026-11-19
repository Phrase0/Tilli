//
//  RepriceReminderTests.swift
//  TilliTests
//
//  共用中場次的改價提醒（spec §7.4）：只有改了會影響收款金額的設定才提醒，
//  提醒在表單關閉後才由上一頁顯示。
//

import XCTest
@testable import Tilli

@MainActor
final class RepriceReminderTests: XCTestCase {

    private let suiteName = "RepriceReminderTests"
    private var defaults: UserDefaults!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private func sharedEvent(discounts: [DiscountModel] = []) -> EventModel {
        let event = EventModel.mock(endDate: nil, dateType: .permanent, discounts: discounts)
        SharedEventRegistry.markShared(event.id, at: now, defaults: defaults)
        return event
    }

    private func productVM(event: EventModel, product: ProductModel) -> AddNewProductViewModel {
        let vm = AddNewProductViewModel(event: event, productToEdit: product)
        vm.sharedDefaults = defaults
        vm.today = { self.now }
        return vm
    }

    // MARK: - 商品單價

    func testPriceChangeOnSharedEventShowsReminder_94() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = productVM(event: event, product: product)

        var edited = product
        edited.price = 55
        XCTAssertTrue(vm.repriceReminderNeeded(for: edited))
    }

    func testRenameOrStockChangeDoesNotShowReminder_94() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60, stock: 10)
        let vm = productVM(event: event, product: product)

        var edited = product
        edited.name = "改名"
        edited.stock = 3
        edited.imageData = Data([1, 2, 3])
        XCTAssertFalse(vm.repriceReminderNeeded(for: edited))
    }

    func testNewProductOnSharedEventDoesNotShowReminder_94() {
        let event = sharedEvent()
        let vm = AddNewProductViewModel(event: event)
        vm.sharedDefaults = defaults
        vm.today = { self.now }

        XCTAssertFalse(vm.repriceReminderNeeded(for: ProductModel.mock(eventId: event.id, price: 60)))
    }

    func testUnsharedEventNeverShowsReminder_94() {
        let event = EventModel.mock(endDate: nil)   // 沒有共用紀錄
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = productVM(event: event, product: product)
        var edited = product
        edited.price = 1
        XCTAssertFalse(vm.repriceReminderNeeded(for: edited))

        let bundle = BundleModel.fixedMock(price: 50, productIds: [product.id])
        let bundleVM = BundleFormViewModel(kind: .fixed, editing: bundle, event: event, products: [product])
        bundleVM.sharedDefaults = defaults
        bundleVM.today = { self.now }
        var editedBundle = bundle
        editedBundle.price = 40
        XCTAssertFalse(bundleVM.repriceReminderNeeded(for: editedBundle))

        let eventVM = AddEventViewModel(eventToEdit: event)
        eventVM.sharedDefaults = defaults
        eventVM.today = { self.now }
        eventVM.discounts = [.percentage(10)]
        XCTAssertFalse(eventVM.repriceReminderNeeded(saved: eventVM.save()))
    }

    func testEndedSharedEventDoesNotShowReminder_94() {
        let calendar = Calendar.current
        let event = EventModel.mock(endDate: calendar.date(byAdding: .day, value: -1, to: now))
        SharedEventRegistry.markShared(event.id, at: now, defaults: defaults)
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = productVM(event: event, product: product)
        var edited = product
        edited.price = 1
        XCTAssertFalse(vm.repriceReminderNeeded(for: edited))
    }

    // MARK: - 套餐／組合價格

    func testBundlePriceChangeShowsReminderButRenameDoesNot_94() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let bundle = BundleModel.fixedMock(name: "套餐", price: 50, productIds: [product.id])
        let vm = BundleFormViewModel(kind: .fixed, editing: bundle, event: event, products: [product])
        vm.sharedDefaults = defaults
        vm.today = { self.now }

        var renamed = bundle
        renamed.name = "新名字"
        XCTAssertFalse(vm.repriceReminderNeeded(for: renamed))

        var repriced = bundle
        repriced.price = 45
        XCTAssertTrue(vm.repriceReminderNeeded(for: repriced))
    }

    func testNewBundleDoesNotShowReminder_94() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = BundleFormViewModel(kind: .fixed, editing: nil, event: event, products: [product])
        vm.sharedDefaults = defaults
        vm.today = { self.now }
        XCTAssertFalse(vm.repriceReminderNeeded(for: BundleModel.fixedMock(price: 50, productIds: [product.id])))
    }

    // MARK: - 折扣

    func testDiscountAddEditDeleteShowReminder_94() {
        let keep = DiscountModel.percentage(10)
        let drop = DiscountModel.amount(5)
        let event = sharedEvent(discounts: [keep, drop])

        func makeVM() -> AddEventViewModel {
            let vm = AddEventViewModel(eventToEdit: event)
            vm.sharedDefaults = defaults
            vm.today = { self.now }
            return vm
        }

        let unchanged = makeVM()
        XCTAssertFalse(unchanged.repriceReminderNeeded(saved: unchanged.save()))
        XCTAssertFalse(unchanged.showsRepriceReminder)

        let added = makeVM()
        added.discounts.append(.amount(20))
        _ = added.save()
        XCTAssertTrue(added.showsRepriceReminder)

        let deleted = makeVM()
        deleted.deleteDiscount(drop)
        _ = deleted.save()
        XCTAssertTrue(deleted.showsRepriceReminder)

        let edited = makeVM()
        edited.discounts[0].value = 15
        _ = edited.save()
        XCTAssertTrue(edited.showsRepriceReminder)
    }

    // MARK: - 顯示時機（InventoryViewModel）

    private func inventoryVM(event: EventModel) -> InventoryViewModel {
        let vm = InventoryViewModel(dataSource: EventDataSource(event: event))
        vm.sharedDefaults = defaults
        vm.today = { self.now }
        return vm
    }

    func testReminderOnlyPresentedAfterPendingIsReleased_94() {
        let vm = inventoryVM(event: sharedEvent())
        vm.presentPendingRepriceReminder()
        XCTAssertFalse(vm.repriceReminderPending, "沒有待處理時不動作")

        vm.noteRepriceSaved()
        XCTAssertFalse(vm.showsRepriceReminder, "表單還沒關閉前不顯示")

        let shown = expectation(description: "shown")
        vm.presentPendingRepriceReminder()
        DispatchQueue.main.async { shown.fulfill() }
        wait(for: [shown], timeout: 1)
        XCTAssertTrue(vm.showsRepriceReminder)
        XCTAssertFalse(vm.repriceReminderPending)
    }

    func testDeletingBundleOnSharedEventQueuesReminder_94() {
        let shared = inventoryVM(event: sharedEvent())
        shared.noteBundleDeleted()
        XCTAssertTrue(shared.repriceReminderPending)

        let unshared = inventoryVM(event: EventModel.mock(endDate: nil))
        unshared.noteBundleDeleted()
        XCTAssertFalse(unshared.repriceReminderPending)
    }
}
