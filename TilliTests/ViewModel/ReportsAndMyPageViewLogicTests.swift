//
//  ReportsAndMyPageViewLogicTests.swift
//  TilliTests
//
//  報表頁、收銀頁、「我的」頁由 ViewModel／Model 提供的計算與狀態：
//  時間範圍的可選日期與重算時機、套餐成員名稱、付款快照、收銀裝置名稱、個人資料、收款碼清單、
//  交易日期分組、低庫存門檻。
//

import XCTest
import CoreData
import UIKit
@testable import Tilli

// MARK: - 時間範圍的可選日期

final class ReportTimeRangeAllowedDatesTests: XCTestCase {

    private let calendar = Calendar.current
    /// 固定的「今天」：測試不讀系統時間
    private lazy var today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
    private func day(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: today)! }

    func testAllowedEndRangeForPermanentIsCappedAt89Days() {
        let event = EventModel.mock(startDate: day(-400), dateType: .permanent)
        var range = ReportTimeRange(event: event, type: .custom, now: today)
        range.customStart = day(-200)

        let allowed = range.allowedEndRange(event: event, now: today)

        XCTAssertEqual(allowed.lowerBound, day(-200))
        XCTAssertEqual(allowed.upperBound, day(-111), "開始日起第 90 天")
    }

    func testAllowedEndRangeForPermanentIsCappedAtToday() {
        let event = EventModel.mock(startDate: day(-400), dateType: .permanent)
        var range = ReportTimeRange(event: event, type: .custom, now: today)
        range.customStart = day(-10)

        XCTAssertEqual(range.allowedEndRange(event: event, now: today.addingTimeInterval(3600)).upperBound, today)
    }

    func testAllowedEndRangeForMultiDayEndsAtTheEventEnd() {
        let event = EventModel.mock(startDate: day(-5), endDate: day(-2).addingTimeInterval(3600), dateType: .multi)
        var range = ReportTimeRange(event: event, type: .custom, now: today)
        range.customStart = day(-4)

        let allowed = range.allowedEndRange(event: event, now: today)

        XCTAssertEqual(allowed.lowerBound, day(-4))
        XCTAssertEqual(allowed.upperBound, day(-2))
    }

    func testAllowedStartRangeRunsFromEventStartToTheChosenEnd() {
        let event = EventModel.mock(startDate: day(-5).addingTimeInterval(7200), endDate: day(0), dateType: .multi)
        var range = ReportTimeRange(event: event, type: .custom, now: today)
        range.customEnd = day(-1).addingTimeInterval(3600)

        let allowed = range.allowedStartRange(event: event)

        XCTAssertEqual(allowed.lowerBound, day(-5))
        XCTAssertEqual(allowed.upperBound, day(-1))
    }

    func testRangeTypeDisplayNamesMatchTheMenuItems() {
        XCTAssertEqual(ReportTimeRange.RangeType.all.displayName, String.localized("timeRangeAll"))
        XCTAssertEqual(ReportTimeRange.RangeType.today.displayName, String.localized("timeRangeToday"))
        XCTAssertEqual(ReportTimeRange.RangeType.recent7.displayName, String.localized("timeRangeRecent7"))
        XCTAssertEqual(ReportTimeRange.RangeType.recent30.displayName, String.localized("timeRangeRecent30"))
        XCTAssertEqual(ReportTimeRange.RangeType.custom.displayName, String.localized("timeRangeCustom"))
    }
}

// MARK: - 報表頁的時間範圍

@MainActor
final class ReportsTimeRangeTests: XCTestCase {

    private var fixture: SectionFixture!
    private var dataSource: EventDataSource!

    override func setUp() async throws {
        try await super.setUp()
        fixture = try SectionFixture()
        dataSource = try fixture.makeDataSource()
    }

    override func tearDown() async throws {
        dataSource = nil
        fixture = nil
        try await super.tearDown()
    }

    private func saveTransaction() throws {
        let productId = try XCTUnwrap(fixture.productIds["大福"])
        let item = SummaryItemModel.mock(productId: productId, name: "大福", price: 50,
                                         categoryId: fixture.categoryIds["甜點"]!, quantity: 1, timestamp: fixture.startDate)
        _ = CDTransactionEntity.make(from: TransactionModel.mock(eventId: fixture.eventId, eventTitle: "測試場次", items: [item],
                                                                 totalAmount: 50, timestamp: fixture.startDate), in: fixture.container.viewContext)
        try fixture.container.viewContext.save()
    }

    /// 進過報表頁、算過一次之後，把交易清單清空當標記：有重算就會變回 1 筆
    private func loadedViewModel() throws -> ReportsViewModel {
        try saveTransaction()
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        viewModel.reloadAllData()
        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
        viewModel.transactionViewModel.transactions = []
        return viewModel
    }

    func testChangingTheRangeTypeRecomputesImmediately() throws {
        let viewModel = try loadedViewModel()

        viewModel.timeRange.type = .today

        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }

    func testCustomDatesRecomputeOnlyWhenTheTypeIsCustom() throws {
        let viewModel = try loadedViewModel()

        viewModel.timeRange.customEnd = fixture.startDate.addingTimeInterval(60)
        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty, "類型不是自訂：改自訂日期不重算")

        viewModel.timeRange.type = .custom
        viewModel.transactionViewModel.transactions = []
        viewModel.timeRange.customEnd = fixture.startDate.addingTimeInterval(120)
        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1)
    }

    func testExportDisabledFollowsTheLoadedTab() async throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        viewModel.reloadAllData()
        XCTAssertTrue(viewModel.isCurrentTabExportDisabled)

        try saveTransaction()
        viewModel.reloadAllData()
        XCTAssertFalse(viewModel.isCurrentTabExportDisabled)
        await viewModel.waitForPrefetch()
        viewModel.selectedTab = .analytics
        XCTAssertFalse(viewModel.isCurrentTabExportDisabled)
    }

    /// 切頁只發出切頁本身那一次變動：多發一次會讓整個工作區重畫、滑動切頁停在一半
    func testSwitchingTabsPublishesOnlyTheTabChange() async throws {
        try saveTransaction()
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        viewModel.reloadAllData()
        await viewModel.waitForPrefetch()
        var changes = 0
        let observer = viewModel.objectWillChange.sink { changes += 1 }
        defer { observer.cancel() }

        viewModel.selectedTab = .performance

        XCTAssertEqual(changes, 1)
        XCTAssertNotNil(viewModel.productPerformanceViewModel.report)
        XCTAssertFalse(viewModel.isCurrentTabExportDisabled)
    }

    /// 進報表頁時，沒在看的分頁立刻在背景算好：滑過去時頁面內容不會在滑到一半時才被換掉
    func testEnteringTheReportsPagePrecomputesTheOtherTabsInTheBackground() async throws {
        try saveTransaction()
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }

        viewModel.reloadAllData()
        XCTAssertEqual(viewModel.transactionViewModel.transactions.count, 1, "正在看的分頁當下就算")
        XCTAssertNil(viewModel.productPerformanceViewModel.report, "其他分頁在背景算")

        await viewModel.waitForPrefetch()
        XCTAssertEqual(viewModel.productPerformanceViewModel.report?.products.count, 1)
        XCTAssertEqual(viewModel.salesAnalyticsViewModel.report?.count, 1)
    }

    /// 改時間範圍時，沒在看的分頁先清掉舊結果（滑過去看到載入中，不是舊範圍的數字），算完才有新結果
    func testChangingTheRangeClearsOtherTabsUntilTheyAreRecomputed() async throws {
        try saveTransaction()
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        viewModel.reloadAllData()
        await viewModel.waitForPrefetch()
        XCTAssertNotNil(viewModel.productPerformanceViewModel.report)

        viewModel.timeRange.type = .today

        XCTAssertNil(viewModel.productPerformanceViewModel.report, "不留舊範圍的數字")
        XCTAssertNil(viewModel.salesAnalyticsViewModel.report)
        viewModel.selectedTab = .performance
        XCTAssertTrue(viewModel.isCurrentTabExportDisabled, "還沒算完不能匯出")
        await viewModel.waitForPrefetch()
        XCTAssertEqual(viewModel.productPerformanceViewModel.report?.products.count, 1)
        XCTAssertFalse(viewModel.isCurrentTabExportDisabled)
    }

    /// 改時間範圍時三頁都重算；上一次還在背景算的結果丟掉，不會蓋掉新的
    func testChangingTheRangeRecomputesEveryTabAndDropsStaleResults() async throws {
        try saveTransaction()
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        viewModel.reloadAllData()

        let before = fixture.startDate.addingTimeInterval(-10 * 86400)
        viewModel.timeRange.customStart = before
        viewModel.timeRange.customEnd = before
        viewModel.timeRange.type = .custom
        await viewModel.waitForPrefetch()

        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)
        XCTAssertEqual(viewModel.productPerformanceViewModel.report?.products.count, 0, "舊範圍的結果沒有蓋過來")
        XCTAssertEqual(viewModel.salesAnalyticsViewModel.report?.count, 0)
    }

    /// 還沒進過報表頁時，匯入後不算（停在別的分頁不浪費時間）
    func testImportBeforeVisitingTheReportsPageDoesNotCompute() throws {
        let viewModel = ReportsViewModel(dataSource: dataSource)
        viewModel.now = { [start = fixture.startDate] in start }
        try saveTransaction()
        NotificationCenter.default.post(name: .localDataDidChange, object: nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(viewModel.transactionViewModel.transactions.isEmpty)
    }
}

// MARK: - 套餐成員名稱

@MainActor
final class BundleMemberNamesTests: XCTestCase {

    func testMemberNamesFollowTheBundleOrderAndSkipMissingProducts() {
        let daifuku = ProductModel.mock(name: "大福")
        let matcha = ProductModel.mock(name: "抹茶")
        let bundle = BundleModel.mock(productIds: [matcha.id, UUID(), daifuku.id])

        XCTAssertEqual(bundle.memberNames(in: [daifuku, matcha]), ["抹茶", "大福"].joinedAsList())
    }

    func testPOSAndInventoryShowTheSameMemberNames() throws {
        let fixture = try SectionFixture()
        let pos = POSViewModel(dataSource: try fixture.makeDataSource(),
                               defaults: UserDefaults(suiteName: "BundleMemberNamesTests")!)
        pos.loadProducts()
        let inventory = InventoryViewModel(dataSource: try fixture.makeDataSource())
        inventory.loadData()
        let teaSet = try XCTUnwrap(pos.fixedBundles.first { $0.id == fixture.teaSetId })

        XCTAssertEqual(pos.memberNames(of: teaSet), ["大福", "抹茶"].joinedAsList())
        let row = try XCTUnwrap(inventory.sections.first { $0.id == .fixedBundles }?.bundles.first)
        XCTAssertEqual(row.summary, pos.memberNames(of: teaSet))
    }
}

// MARK: - 付款快照

final class CheckoutSummaryPaymentSnapshotTests: XCTestCase {

    private let category = CategoryModel.mock(name: "甜點")
    /// 固定的「現在」：測試不讀系統時間
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    private func pricing() -> (CartPricing, ProductModel) {
        let daifuku = ProductModel.mock(name: "大福", price: 40, categoryId: category.id)
        var cart = Cart()
        cart.productQuantities[daifuku.id] = 2
        let pricing = CartPricing.price(cart: cart, products: [daifuku.id: daifuku], bundles: [:],
                                        categories: [category], selectedDiscounts: [], currency: .twd)
        return (pricing, daifuku)
    }

    func testPaymentSnapshotUsesTheInjectedNow() {
        let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)
        let viewModel = CheckoutSummaryViewModel()
        viewModel.now = { fixedNow }
        let (pricing, _) = pricing()

        let snapshot = viewModel.makePaymentSnapshot(pricing: pricing, categoryName: { _ in "甜點" })

        XCTAssertEqual(snapshot.total, 80)
        XCTAssertEqual(snapshot.items.map(\.quantity), [2])
        XCTAssertEqual(snapshot.items.map(\.timestamp), [fixedNow])
        XCTAssertEqual(snapshot.items.map(\.category), ["甜點"])
        XCTAssertNil(snapshot.occurredAt, "沒開補記帳就是現在")
    }

    func testPaymentSnapshotCarriesTheBackdatedDate() {
        let viewModel = CheckoutSummaryViewModel()
        let (pricing, _) = pricing()
        viewModel.now = { self.fixedNow }
        viewModel.toggleBackdatedMode(for: EventModel.mock(startDate: fixedNow.addingTimeInterval(-86_400 * 2), dateType: .permanent))
        let backdated = fixedNow.addingTimeInterval(-86_400)
        viewModel.backdatedDate = backdated

        let snapshot = viewModel.makePaymentSnapshot(pricing: pricing, categoryName: { _ in "甜點" })

        XCTAssertEqual(snapshot.occurredAt, backdated)
    }

    func testCheckoutKeepsTheSnapshotAndNavigatesWhenTheDateIsValid() {
        let viewModel = CheckoutSummaryViewModel()
        let (pricing, _) = pricing()
        viewModel.now = { self.fixedNow }
        let event = EventModel.mock(startDate: fixedNow, dateType: .single)

        viewModel.checkout(pricing: pricing, categoryName: { _ in "甜點" }, event: event, destination: .ePayment)

        XCTAssertEqual(viewModel.paymentSnapshot?.total, 80)
        XCTAssertTrue(viewModel.navigateToEPayment)
        XCTAssertFalse(viewModel.navigateToCashPayment)
    }

    func testCheckoutOutsideTheEventDateWarnsAndDoesNotNavigate() {
        let viewModel = CheckoutSummaryViewModel()
        let (pricing, _) = pricing()
        viewModel.now = { self.fixedNow }
        let event = EventModel.mock(startDate: fixedNow.addingTimeInterval(86_400 * 3), dateType: .single)

        viewModel.checkout(pricing: pricing, categoryName: { _ in "甜點" }, event: event, destination: .cash)

        XCTAssertTrue(viewModel.showDateWarning)
        XCTAssertFalse(viewModel.navigateToCashPayment)
    }
}

// MARK: - 收銀裝置名稱

@MainActor
final class DeviceNameViewModelTests: XCTestCase {

    private var defaults: UserDefaults!

    override func setUp() async throws {
        try await super.setUp()
        defaults = UserDefaults(suiteName: "DeviceNameViewModelTests")
        defaults.removePersistentDomain(forName: "DeviceNameViewModelTests")
    }

    func testEditStartsWithTheSavedNameOrBlank() {
        XCTAssertEqual(DeviceNameViewModel(mode: .edit, defaults: defaults, deviceModel: "iPhone").name, "")

        DeviceName.set("櫃台", defaults: defaults)
        XCTAssertEqual(DeviceNameViewModel(mode: .edit, defaults: defaults, deviceModel: "iPhone").name, "櫃台")
        XCTAssertEqual(DeviceNameViewModel(mode: .required, defaults: defaults, deviceModel: "iPhone").name, "")
    }

    func testEditSavingBlankFallsBackToTheDeviceModel() {
        DeviceName.set("櫃台", defaults: defaults)
        let viewModel = DeviceNameViewModel(mode: .edit, defaults: defaults, deviceModel: "iPhone")
        viewModel.name = "  "

        XCTAssertTrue(viewModel.save())
        XCTAssertEqual(viewModel.currentName, "iPhone")
        XCTAssertNil(DeviceNameViewModel.savedName(defaults: defaults, deviceModel: "iPhone"))
    }

    func testRequiredSheetCannotSaveBlankAndTrimsTheName() {
        let viewModel = DeviceNameViewModel(mode: .required, defaults: defaults, deviceModel: "iPhone")
        viewModel.name = "\u{3000} "
        XCTAssertFalse(viewModel.canSave)
        XCTAssertFalse(viewModel.save())
        XCTAssertFalse(DeviceName.isCustomized(defaults: defaults))

        viewModel.name = " 小幫手 "
        XCTAssertTrue(viewModel.canSave)
        XCTAssertTrue(viewModel.save())
        XCTAssertEqual(DeviceName.current(defaults: defaults), "小幫手")
    }

    func testSavedLabelShowsOnlyACustomName() {
        XCTAssertNil(DeviceNameViewModel.savedName(defaults: defaults, deviceModel: "iPhone"))

        DeviceName.set("櫃台", defaults: defaults)
        XCTAssertEqual(DeviceNameViewModel.savedName(defaults: defaults, deviceModel: "iPhone"), "櫃台",
                       "每次讀都是目前的設定")
    }
}

// MARK: - 「我的」與個人資料編輯共用的 ViewModel

@MainActor
final class ProfileSharedViewModelTests: XCTestCase {

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { ctx in
            UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    func testNothingLoadsBeforeTheRepositoryIsInjected() {
        let viewModel = ProfileEditViewModel()
        viewModel.load()
        XCTAssertNil(viewModel.profile)
        viewModel.name = "小明"
        XCTAssertFalse(viewModel.saveProfile())
        XCTAssertFalse(viewModel.showingSaveFailed, "沒寫入就不算存檔失敗")
    }

    func testSavedProfileShowsOnMyPageWithInitials() {
        let repository = UserRepository(container: TestStore.makeInMemoryContainer())
        let viewModel = ProfileEditViewModel()
        viewModel.updateDataManagers(userRepository: repository)
        viewModel.reloadSaved()
        XCTAssertEqual(viewModel.nameInitials, "")

        viewModel.load()
        viewModel.name = "王小明"
        XCTAssertTrue(viewModel.saveProfile())
        XCTAssertFalse(viewModel.showingSaveFailed)
        viewModel.reloadSaved()

        XCTAssertEqual(viewModel.profile?.name, "王小明")
        XCTAssertEqual(viewModel.nameInitials, "王小")
    }

    func testFailedSaveReturnsFalseAndKeepsTheSavedProfile() {
        let store = TestStore.makeInMemoryContainer()
        XCTAssertTrue(UserRepository(container: store).saveProfile(UserProfileModel(id: UUID(), name: "王小明", imageData: nil)))
        let failing = TestStore.makeFetchFailingContainer(sharing: store)
        let viewModel = ProfileEditViewModel()
        viewModel.updateDataManagers(userRepository: UserRepository(container: failing.container))
        viewModel.load()
        failing.context.shouldFail = { $0.entityName == "CDUserProfileEntity" }

        viewModel.name = "林大華"

        XCTAssertFalse(viewModel.saveProfile(), "存檔失敗時編輯頁不關")
        XCTAssertEqual(viewModel.profile?.name, "王小明", "不把沒存進去的內容當成已儲存")
        XCTAssertFalse(viewModel.isSaving)
        XCTAssertTrue(viewModel.showingSaveFailed, "顯示「無法儲存」")
        XCTAssertEqual(viewModel.name, "林大華", "填的內容不動")
    }

    func testReturningToMyPageDropsAnUnsavedPhoto() {
        let repository = UserRepository(container: TestStore.makeInMemoryContainer())
        let viewModel = ProfileEditViewModel()
        viewModel.updateDataManagers(userRepository: repository)
        viewModel.load()
        viewModel.selectedImage = image()
        XCTAssertNotNil(viewModel.displayImage)

        viewModel.reloadSaved()   // 編輯頁按取消，回到「我的」頁

        XCTAssertNil(viewModel.selectedImage)
        XCTAssertNil(viewModel.displayImage)
    }

    func testMyPageDeviceNameReadsTheCurrentSetting() {
        let defaults = UserDefaults(suiteName: "ProfileSharedViewModelTests")!
        defaults.removePersistentDomain(forName: "ProfileSharedViewModelTests")
        let viewModel = ProfileEditViewModel(defaults: defaults)

        DeviceName.set("櫃台", defaults: defaults)

        XCTAssertEqual(viewModel.deviceName, "櫃台")
    }
}

// MARK: - 收款碼清單

final class QRCodeListViewModelTests: XCTestCase {

    private var repository: QRCodeRepository!

    override func setUp() {
        super.setUp()
        repository = QRCodeRepository(container: TestStore.makeInMemoryContainer())
    }

    private func loadedViewModel() throws -> (QRCodeListViewModel, [QRCodeModel]) {
        let codes = try ["街口", "Line Pay", "台灣Pay"].map { try XCTUnwrap(repository.add(name: $0, imageData: nil)) }
        let viewModel = QRCodeListViewModel()
        viewModel.updateDataManagers(qrCodeRepository: repository)
        viewModel.load()
        return (viewModel, codes)
    }

    func testListShowsTheRepositoryCodesInOrder() throws {
        let (viewModel, _) = try loadedViewModel()

        XCTAssertEqual(viewModel.qrCodes.map(\.name), ["街口", "Line Pay", "台灣Pay"])
        XCTAssertTrue(viewModel.canReorder)
    }

    func testMovingAndDeletingUpdateTheList() throws {
        let (viewModel, codes) = try loadedViewModel()

        viewModel.move(from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(viewModel.qrCodes.map(\.name), ["台灣Pay", "街口", "Line Pay"])

        viewModel.pendingDelete = codes[0]
        viewModel.confirmDelete()
        XCTAssertEqual(viewModel.qrCodes.map(\.name), ["台灣Pay", "Line Pay"])
        XCTAssertNil(viewModel.pendingDelete)
    }

    func testReorderNeedsTwoCodes() throws {
        _ = try XCTUnwrap(repository.add(name: "街口", imageData: nil))
        let viewModel = QRCodeListViewModel()
        viewModel.updateDataManagers(qrCodeRepository: repository)
        viewModel.load()

        XCTAssertFalse(viewModel.canReorder)
    }

    func testEPaymentPageLoadsCodesAndPicksTheDefault() throws {
        let codes = try ["街口", "Line Pay"].map { try XCTUnwrap(repository.add(name: $0, imageData: nil)) }
        let snapshot = PaymentSnapshot(items: [], bundleDeductions: [], discounts: [], total: 100, occurredAt: nil)
        let viewModel = EPaymentViewModel(event: .mock(), snapshot: snapshot)
        let container = TestStore.makeInMemoryContainer()
        viewModel.updateDataManagers(ledgerWriter: LedgerWriter(container: container),
                                     productRepository: ProductRepository(container: container),
                                     qrCodeRepository: repository)
        let defaults = UserDefaults(suiteName: "QRCodeListViewModelTests")!
        defaults.removePersistentDomain(forName: "QRCodeListViewModelTests")

        viewModel.loadQRCodes(defaults: defaults)

        XCTAssertEqual(viewModel.qrCodes.map(\.id), codes.map(\.id))
        XCTAssertTrue(viewModel.showsQRCodePicker)
        XCTAssertEqual(viewModel.selectedQRCode?.id, codes[0].id)
        XCTAssertNil(viewModel.selectedQRImage, "沒有圖片不能完成付款")
        viewModel.selectedQRCodeId = UUID()
        XCTAssertEqual(viewModel.selectedQRCode?.id, codes[0].id, "選的已不在清單裡就退回第一個")
    }
}

// MARK: - 交易日期分組、低庫存門檻

final class TransactionGroupAndStockRuleTests: XCTestCase {

    func testDailyGroupIdIsItsDateAndTotalsUseTheSharedSum() {
        let date = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_700_000_000))
        let kept = TransactionModel.mock(totalAmount: Decimal(string: "10.5")!)
        let voided = TransactionModel.mock(totalAmount: 4)
        let group = DailyTransactionGroup(date: date, effectiveTransactions: [kept, kept], transactions: [kept, kept, voided])

        XCTAssertEqual(group.id, date)
        XCTAssertEqual(group.totalAmount, [kept, kept].total)
        XCTAssertEqual(group.totalAmount, 21)
        XCTAssertEqual(group.voidedAmount, 4)
    }

    func testLowStockIsBelowTheNamedThreshold() {
        func item(_ stock: Int) -> InventoryProductItem {
            InventoryProductItem(id: UUID(), product: .mock(stock: stock), changes: [])
        }
        XCTAssertEqual(InventoryRules.lowStockThreshold, 3)
        XCTAssertTrue(item(InventoryRules.lowStockThreshold - 1).isLowStock)
        XCTAssertFalse(item(InventoryRules.lowStockThreshold).isLowStock)
        XCTAssertTrue(item(-1).isLowStock, "超賣也算低庫存")
    }
}
