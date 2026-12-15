//
//  RepriceReminderTests.swift
//  TilliTests
//
//  共用中場次的改價提醒：只有改了會影響收款金額的設定才提醒，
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
        let vm = AddNewProductViewModel(event: event, products: [], transactionIndex: .empty, productToEdit: product)
        vm.sharedDefaults = defaults
        vm.today = { self.now }
        return vm
    }

    // MARK: - 商品單價

    func testPriceChangeOnSharedEventShowsReminder() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = productVM(event: event, product: product)

        var edited = product
        edited.price = 55
        XCTAssertTrue(vm.repriceReminderNeeded(for: edited))
    }

    func testRenameOrStockChangeDoesNotShowReminder() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60, stock: 10)
        let vm = productVM(event: event, product: product)

        var edited = product
        edited.name = "改名"
        edited.stock = 3
        edited.imageData = Data([1, 2, 3])
        XCTAssertFalse(vm.repriceReminderNeeded(for: edited))
    }

    func testNewProductOnSharedEventDoesNotShowReminder() {
        let event = sharedEvent()
        let vm = AddNewProductViewModel(event: event, products: [], transactionIndex: .empty)
        vm.sharedDefaults = defaults
        vm.today = { self.now }

        XCTAssertFalse(vm.repriceReminderNeeded(for: ProductModel.mock(eventId: event.id, price: 60)))
    }

    func testUnsharedEventNeverShowsReminder() {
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
        eventVM.discountEditor.discounts = [.percentage(10)]
        XCTAssertFalse(eventVM.repriceReminderNeeded(saved: eventVM.save()))
    }

    func testEndedSharedEventDoesNotShowReminder() {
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

    func testBundlePriceChangeShowsReminderButRenameDoesNot() {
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

    func testNewBundleDoesNotShowReminder() {
        let event = sharedEvent()
        let product = ProductModel.mock(eventId: event.id, price: 60)
        let vm = BundleFormViewModel(kind: .fixed, editing: nil, event: event, products: [product])
        vm.sharedDefaults = defaults
        vm.today = { self.now }
        XCTAssertFalse(vm.repriceReminderNeeded(for: BundleModel.fixedMock(price: 50, productIds: [product.id])))
    }

    // MARK: - 折扣

    func testDiscountAddEditDeleteShowReminder() {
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
        added.discountEditor.discounts.append(.amount(20))
        _ = added.save()
        XCTAssertTrue(added.showsRepriceReminder)

        let deleted = makeVM()
        deleted.discountEditor.deleteDiscount(drop)
        _ = deleted.save()
        XCTAssertTrue(deleted.showsRepriceReminder)

        let edited = makeVM()
        edited.discountEditor.discounts[0].value = 15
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

    func testReminderOnlyPresentedAfterPendingIsReleased() {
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

    func testBundlesChangedOnSharedEventQueuesReminder() {
        let shared = inventoryVM(event: sharedEvent())
        shared.noteBundlesChanged()
        XCTAssertTrue(shared.repriceReminderPending)

        let unshared = inventoryVM(event: EventModel.mock(endDate: nil))
        unshared.noteBundlesChanged()
        XCTAssertFalse(unshared.repriceReminderPending)
    }
}

/// 規則本身（`RepriceReminder`）：只看有沒有改到收款金額；共用中由呼叫端傳入，且只在有改價時才讀
final class RepriceReminderRuleTests: XCTestCase {

    func testProductAndBundleNeedReminderOnlyWhenEditedPriceChangesOnSharedEvent() {
        let product = ProductModel.mock(price: 60)
        var repriced = product
        repriced.price = 55
        var renamed = product
        renamed.name = "改名"

        XCTAssertTrue(RepriceReminder.isNeeded(original: product, saved: repriced, eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: product, saved: repriced, eventIsShared: false))
        XCTAssertFalse(RepriceReminder.isNeeded(original: product, saved: renamed, eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: nil, saved: product, eventIsShared: true), "新增不算")

        let bundle = BundleModel.fixedMock(price: 50)
        var repricedBundle = bundle
        repricedBundle.price = 45
        XCTAssertTrue(RepriceReminder.isNeeded(original: bundle, saved: repricedBundle, eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: nil, saved: bundle, eventIsShared: true))
    }

    func testEventDiscountChangeIgnoresOrderAndIds() {
        let event = EventModel.mock(discounts: [.percentage(10), .amount(5)])
        let reordered = EventModel.mock(id: event.id, discounts: [.amount(5), .percentage(10)])
        let changed = EventModel.mock(id: event.id, discounts: [.percentage(15), .amount(5)])

        XCTAssertFalse(RepriceReminder.isNeeded(original: event, saved: reordered, eventIsShared: true))
        XCTAssertTrue(RepriceReminder.isNeeded(original: event, saved: changed, eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: nil, saved: changed, eventIsShared: true), "新場次不算")
    }

    func testSharedStateIsOnlyReadWhenPriceChanged() {
        let product = ProductModel.mock(price: 60)
        var read = false
        func shared() -> Bool { read = true; return true }
        _ = RepriceReminder.isNeeded(original: product, saved: product, eventIsShared: shared())
        XCTAssertFalse(read)
    }

    func testDeletingBundleNeedsReminderOnlyOnSharedEvent() {
        XCTAssertTrue(RepriceReminder.isNeededAfterDeletingBundle(eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeededAfterDeletingBundle(eventIsShared: false))
    }

    // MARK: - 套餐／組合的品項、件數、新增組合

    func testBundleMembersChangedNeedsReminder() {
        let bundle = BundleModel.fixedMock(price: 50)
        var edited = bundle
        edited.productIds = [bundle.productIds[0], UUID()]
        XCTAssertTrue(RepriceReminder.isNeeded(original: bundle, saved: edited, eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: bundle, saved: edited, eventIsShared: false))
    }

    func testBundleMembersReorderedNeedsNoReminder() {
        let bundle = BundleModel.fixedMock(price: 50)
        var reordered = bundle
        reordered.productIds.reverse()
        XCTAssertFalse(RepriceReminder.isNeeded(original: bundle, saved: reordered, eventIsShared: true))
    }

    func testComboCountChangedNeedsReminder() {
        let combo = BundleModel.comboMock(count: 2)
        var edited = combo
        edited.mode = .chooseAny(count: 3)
        XCTAssertTrue(RepriceReminder.isNeeded(original: combo, saved: edited, eventIsShared: true))
    }

    func testNewComboNeedsReminder() {
        XCTAssertTrue(RepriceReminder.isNeeded(original: nil, saved: BundleModel.comboMock(), eventIsShared: true))
        XCTAssertFalse(RepriceReminder.isNeeded(original: nil, saved: BundleModel.comboMock(), eventIsShared: false))
    }

    func testNewFixedBundleNeedsNoReminder() {
        XCTAssertFalse(RepriceReminder.isNeeded(original: nil, saved: BundleModel.fixedMock(), eventIsShared: true))
    }

    // MARK: - 刪商品／類別的影響

    func testDeletionImpactNeedsReminderWhenShared() {
        let deletedBundle = BundleDeletionImpact(deletedBundles: [.fixedMock()], trimmedCombos: [], deletedCombos: [])
        let deletedCombo = BundleDeletionImpact(deletedBundles: [], trimmedCombos: [], deletedCombos: [.comboMock()])
        let trimmedCombo = BundleDeletionImpact(deletedBundles: [], trimmedCombos: [.comboMock()], deletedCombos: [])

        for impact in [deletedBundle, deletedCombo, trimmedCombo] {
            XCTAssertTrue(RepriceReminder.isNeeded(afterDeleting: impact, eventIsShared: true))
            XCTAssertFalse(RepriceReminder.isNeeded(afterDeleting: impact, eventIsShared: false))
        }
    }

    func testEmptyImpactDoesNotReadSharedState() {
        var read = false
        func shared() -> Bool { read = true; return true }
        XCTAssertFalse(RepriceReminder.isNeeded(afterDeleting: .none, eventIsShared: shared()))
        XCTAssertFalse(read)
    }
}
