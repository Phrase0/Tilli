//
//  InventoryProductDetailViewModelTests.swift
//  TilliTests
//
//  商品詳細頁：刪除／下架／上架流程（確認視窗先列出對套餐／組合的影響；結果提示等確認視窗關閉後才顯示，
//  SwiftUI 關閉 alert 時會把 alert 設回 nil）、異動紀錄跟著時間範圍、匯入重載後更新。
//  （原本在管理商品頁 `InventoryDeletionFlowTests`，2026-12-07 改版搬到詳細頁）
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class InventoryProductDetailViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var event: CDEventEntity!
    private var category: CDCategoryEntity!
    private var products: [String: CDProductEntity] = [:]

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
        event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date().addingTimeInterval(-10 * 86_400)
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.permanent.rawValue
        category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "甜點"
        category.isDisabled = false
        category.sortOrder = 0
        category.eventId = event.id
        for (index, name) in ["大福", "抹茶", "紅豆"].enumerated() {
            let product = CDProductEntity(context: context)
            product.id = UUID()
            product.eventId = event.id
            product.name = name
            product.price = 50
            product.stock = 10
            product.categoryId = category.id
            product.isDisabled = false
            product.sortOrder = Int16(index)
            product.createdAt = Date()
            products[name] = product
        }
        let ids = ["大福", "抹茶", "紅豆"].map { products[$0]!.id }
        event.insertBundles([
            BundleModel.fixedMock(name: "下午茶套餐", price: 90, productIds: [ids[0], ids[1]]),
            BundleModel.comboMock(name: "任選兩件", price: 90, count: 2, productIds: ids),
        ])
        try context.save()
    }

    override func tearDown() async throws {
        products = [:]
        category = nil
        event = nil
        container = nil
        try await super.tearDown()
    }

    private func makeDataSource() throws -> EventDataSource {
        let model = try XCTUnwrap(EventRepository(container: container).fetchEvent(by: event.id))
        return EventDataSource.attached(model, container: container)
    }

    private func makeViewModel(_ name: String, dataSource: EventDataSource? = nil,
                               isOpenedFromBundle: Bool = false) throws -> InventoryProductDetailViewModel {
        let viewModel = InventoryProductDetailViewModel(dataSource: try dataSource ?? makeDataSource(),
                                                        productId: products[name]!.id,
                                                        isOpenedFromBundle: isOpenedFromBundle)
        viewModel.updateRepositories(productRepository: ProductRepository(container: container))
        return viewModel
    }

    private func sell(_ product: CDProductEntity) throws {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = 50
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date()
        transaction.items = [.mock(productId: product.id, categoryId: category.id, quantity: 1)]
        try context.save()
    }

    private func addChange(_ amount: Int, to product: CDProductEntity, at time: Date) throws {
        let change = InventoryChangeModel(productId: product.id, change: amount, reason: .purchase,
                                          customReason: nil, timestamp: time)
        InventoryChangeRepository.insertChange(change, eventId: event.id, at: time, in: context)
        try context.save()
    }

    /// SwiftUI 在 alert 按鈕動作前後把 alert 設回 nil，接著 View 呼叫 `alertDidDismiss`
    private func dismissAlert(_ viewModel: InventoryProductDetailViewModel) async {
        viewModel.alert = nil
        viewModel.alertDidDismiss()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
    }

    // MARK: - 確認視窗

    func testDeleteConfirmationListsImpact() throws {
        let viewModel = try makeViewModel("大福")

        viewModel.handleDeleteAction()

        XCTAssertTrue(viewModel.alert?.isConfirmation == true)
        XCTAssertTrue(viewModel.alert?.title?.contains("大福") == true, "\(String(describing: viewModel.alert?.title))")
        let message = viewModel.alert?.message ?? ""
        XCTAssertTrue(message.contains("下午茶套餐"), message)
        XCTAssertTrue(message.contains("任選兩件"), message)
    }

    func testDeleteConfirmationWithoutImpactKeepsPlainText() throws {
        try event.removeAllBundles()
        try context.save()
        let viewModel = try makeViewModel("紅豆")

        viewModel.handleDeleteAction()

        XCTAssertNil(viewModel.alert?.title)
        XCTAssertEqual(viewModel.alert?.message, String.localized("productDetailConfirmDelete"))
    }

    func testConfirmedDeleteCascadesAndClearsProduct() async throws {
        let dataSource = try makeDataSource()
        let viewModel = try makeViewModel("大福", dataSource: dataSource)
        viewModel.handleDeleteAction()
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.product, "刪除後沒有商品，畫面返回上一頁")
        XCTAssertEqual(dataSource.bundles.filter { $0.kind == .fixed }.map(\.name), [], "套餐一併刪除")
        XCTAssertTrue(viewModel.didAffectBundles, "連帶刪掉套餐：清單要判斷是否提醒改價")
        XCTAssertEqual(dataSource.bundles.first { $0.kind == .chooseAny }?.productIds.count, 2, "組合拿掉大福")
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert, "成功時不跳提示")
    }

    func testDeleteThatOnlyTrimsComboStillAffectsBundles() throws {
        let dataSource = try makeDataSource()
        let viewModel = try makeViewModel("紅豆", dataSource: dataSource)
        viewModel.handleDeleteAction()
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.product)
        XCTAssertEqual(dataSource.bundles.count, 2, "組合只拿掉紅豆，沒有刪除套餐或組合")
        XCTAssertTrue(viewModel.didAffectBundles, "組合少了品項也會改變收款金額")
    }

    func testDeleteWithoutBundleImpactAffectsNoBundle() throws {
        try event.removeAllBundles()
        try context.save()
        let viewModel = try makeViewModel("紅豆")
        viewModel.handleDeleteAction()
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.product)
        XCTAssertFalse(viewModel.didAffectBundles)
    }

    func testOnlyUnsoldProductsCanBeDeleted() throws {
        try sell(products["大福"]!)

        XCTAssertFalse(try makeViewModel("大福").canDelete, "賣過的只能下架")
        XCTAssertTrue(try makeViewModel("抹茶").canDelete, "沒賣過的下架、刪除都可以")
    }

    // MARK: - 結果提示在確認視窗關閉後才顯示

    func testFailureMessageShownAfterConfirmationCloses() async throws {
        let viewModel = try makeViewModel("大福")
        let daifuku = products["大福"]!
        viewModel.handleDeleteAction()
        try sell(daifuku)   // 確認前在別處賣出 → repository 拒絕
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.alert, "按鈕動作裡不設 alert（會被 SwiftUI 關閉 alert 時蓋掉）")
        let message = try XCTUnwrap(viewModel.pendingResultMessage)

        await dismissAlert(viewModel)

        XCTAssertEqual(viewModel.alert?.message, message, "確認視窗關閉後顯示結果")
        XCTAssertNil(viewModel.pendingResultMessage)
        XCTAssertFalse(viewModel.alert?.isConfirmation ?? true, "結果提示是一般提醒，不是確認視窗")
        XCTAssertNil(daifuku.deletedAt)
        XCTAssertNotNil(viewModel.product)
    }

    func testRestoreAndDisableStillWorkAfterFailedDelete() async throws {
        let daifuku = products["大福"]!
        let viewModel = try makeViewModel("大福")

        // 刪除失敗 → 看完結果提示
        viewModel.handleDeleteAction()
        try sell(daifuku)
        let deleteConfirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil
        viewModel.confirmAlert(deleteConfirmation)
        await dismissAlert(viewModel)
        XCTAssertNotNil(viewModel.alert)
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert)

        // 下架（有交易只能下架）
        viewModel.handleDisableAction()
        let disableConfirmation = try XCTUnwrap(viewModel.alert, "下架確認可以出現")
        viewModel.alert = nil
        viewModel.confirmAlert(disableConfirmation)
        XCTAssertTrue(daifuku.isDisabled, "下架成功")
        XCTAssertEqual(viewModel.product?.isDisabled, true)
        await dismissAlert(viewModel)

        // 上架
        viewModel.handleRestoreAction()
        let restoreConfirmation = try XCTUnwrap(viewModel.alert, "上架確認可以出現")
        viewModel.alert = nil
        viewModel.confirmAlert(restoreConfirmation)
        XCTAssertFalse(daifuku.isDisabled, "上架成功")
    }

    // MARK: - 異動紀錄

    func testAllChangesListedRegardlessOfEventDates() throws {
        let now = Date()
        try addChange(5, to: products["大福"]!, at: now.addingTimeInterval(-60))
        try addChange(3, to: products["大福"]!, at: now.addingTimeInterval(-40 * 86_400))
        try addChange(9, to: products["抹茶"]!, at: now.addingTimeInterval(-60))
        let viewModel = try makeViewModel("大福")
        viewModel.loadData()

        XCTAssertEqual(viewModel.days.count, 2, "場次開始前（40 天前）的進貨也列出")
        XCTAssertEqual(viewModel.days.flatMap(\.groups).count, 2, "只列這個商品的異動")
    }

    func testGroupExpandsAndCollapses() throws {
        let now = Date()
        try addChange(5, to: products["大福"]!, at: now.addingTimeInterval(-120))
        try addChange(2, to: products["大福"]!, at: now.addingTimeInterval(-60))
        let viewModel = try makeViewModel("大福")
        viewModel.loadData()
        let group = try XCTUnwrap(viewModel.days.first?.groups.first)

        XCTAssertEqual(group.count, 2)
        XCTAssertFalse(viewModel.isExpanded(group), "預設收合")
        viewModel.toggle(group)
        XCTAssertTrue(viewModel.isExpanded(group))
        viewModel.toggle(group)
        XCTAssertFalse(viewModel.isExpanded(group))
    }

    func testDetailRefreshesAfterImportReload() throws {
        let dataSource = try makeDataSource()
        let viewModel = try makeViewModel("大福", dataSource: dataSource)
        XCTAssertEqual(viewModel.product?.stock, 10)

        products["大福"]!.stock = 3
        try context.save()
        dataSource.reload()
        dataSource.didReloadAfterImport.send()

        XCTAssertEqual(viewModel.product?.stock, 3)
    }

    func testOversoldShowsWarning() throws {
        products["大福"]!.stock = -2
        try context.save()
        let viewModel = try makeViewModel("大福")

        XCTAssertEqual(viewModel.stockWarning, String.localized("inventoryChangeOversold"))
    }

    func testNormalStockShowsNoWarning() throws {
        XCTAssertNil(try makeViewModel("大福").stockWarning, "庫存正常時不顯示狀態")
    }

    // MARK: - 從套餐進來

    func testOpenedFromBundleOnlyViewsAndAdjustsStock() throws {
        let fromBundle = try makeViewModel("大福", isOpenedFromBundle: true)
        XCTAssertFalse(fromBundle.showsActionMenu, "從套餐進來沒有 ⋯（編輯、下架、刪除）")
        XCTAssertTrue(fromBundle.canAdjustStock, "可以調整庫存")

        let fromList = try makeViewModel("大福")
        XCTAssertTrue(fromList.showsActionMenu)
        XCTAssertTrue(fromList.canAdjustStock)
    }
}
