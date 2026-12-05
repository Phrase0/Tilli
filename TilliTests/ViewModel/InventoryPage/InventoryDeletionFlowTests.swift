//
//  InventoryDeletionFlowTests.swift
//  TilliTests
//
//  管理商品頁的刪除／下架／上架流程：確認視窗先列出對套餐／組合的影響；
//  確認後的結果提示等確認視窗關閉後才顯示（SwiftUI 關閉 alert 時會把 alert 設回 nil）。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class InventoryDeletionFlowTests: XCTestCase {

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
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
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
            product.categoryId = category.id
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

    private func makeViewModel() throws -> InventoryViewModel {
        let model = try XCTUnwrap(EventRepository(container: container).fetchEvent(by: event.id))
        let dataSource = EventDataSource(event: model)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        let viewModel = InventoryViewModel(dataSource: dataSource)
        viewModel.updateRepositories(
            productRepository: ProductRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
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
        transaction.eventId = event.id
        try context.save()
    }

    /// SwiftUI 在 alert 按鈕動作前後把 alert 設回 nil，接著 View 呼叫 `alertDidDismiss`
    private func dismissAlert(_ viewModel: InventoryViewModel) async {
        viewModel.alert = nil
        viewModel.alertDidDismiss()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
    }

    // MARK: - 確認視窗

    func testDeleteConfirmationListsImpact() throws {
        let viewModel = try makeViewModel()

        viewModel.handleDeleteAction(for: products["大福"]!.id)

        XCTAssertNotNil(viewModel.alert)
        XCTAssertEqual(viewModel.alert?.productId, products["大福"]!.id)
        XCTAssertTrue(viewModel.alert?.title?.contains("大福") == true, "\(String(describing: viewModel.alert?.title))")
        let message = viewModel.alert?.message ?? ""
        XCTAssertTrue(message.contains("下午茶套餐"), message)
        XCTAssertTrue(message.contains("任選兩件"), message)
    }

    func testDeleteConfirmationWithoutImpactKeepsPlainText() throws {
        let viewModel = try makeViewModel()

        // 清空套餐與組合 → 紅豆沒被用到
        try event.removeAllBundles()
        try context.save()
        viewModel.loadData()
        viewModel.handleDeleteAction(for: products["紅豆"]!.id)

        XCTAssertNil(viewModel.alert?.title)
        XCTAssertEqual(viewModel.alert?.message, String.localized("productDetailConfirmDelete"))
    }

    func testConfirmedDeleteCascadesAndReloads() async throws {
        let viewModel = try makeViewModel()
        viewModel.handleDeleteAction(for: products["大福"]!.id)
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.pendingResultMessage)
        XCTAssertEqual(viewModel.fixedBundles.map(\.name), [], "套餐一併刪除")
        XCTAssertEqual(viewModel.comboBundles.first?.productIds.count, 2, "組合拿掉大福")
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert, "成功時不跳提示")
    }

    func testOnlyUnsoldProductsCanBeDeleted() throws {
        try sell(products["大福"]!)
        let viewModel = try makeViewModel()

        XCTAssertFalse(viewModel.canDeleteProduct(products["大福"]!.id), "賣過的只能下架")
        XCTAssertTrue(viewModel.canDeleteProduct(products["抹茶"]!.id), "沒賣過的下架、刪除都可以")
    }

    // MARK: - 結果提示在確認視窗關閉後才顯示

    func testFailureMessageShownAfterConfirmationCloses() async throws {
        let viewModel = try makeViewModel()
        let daifuku = products["大福"]!
        viewModel.handleDeleteAction(for: daifuku.id)
        try sell(daifuku)   // 確認前在別處賣出 → repository 拒絕
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.alert, "按鈕動作裡不設 alert（會被 SwiftUI 關閉 alert 時蓋掉）")
        let message = try XCTUnwrap(viewModel.pendingResultMessage)

        await dismissAlert(viewModel)

        XCTAssertNotNil(viewModel.alert, "確認視窗關閉後顯示結果")
        XCTAssertEqual(viewModel.alert?.message, message)
        XCTAssertNil(viewModel.pendingResultMessage)
        XCTAssertNil(viewModel.alert?.productId, "結果提示是一般提醒，不是確認視窗")
        XCTAssertNil(daifuku.deletedAt)
    }

    func testRestoreAndDisableStillWorkAfterFailedDelete() async throws {
        let viewModel = try makeViewModel()
        let daifuku = products["大福"]!
        let redBean = products["紅豆"]!
        redBean.isDisabled = true
        try context.save()
        viewModel.loadData()

        // 刪除失敗 → 看完結果提示
        viewModel.handleDeleteAction(for: daifuku.id)
        try sell(daifuku)
        let deleteConfirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil
        viewModel.confirmAlert(deleteConfirmation)
        await dismissAlert(viewModel)
        XCTAssertNotNil(viewModel.alert)
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert)

        // 上架
        viewModel.handleRestoreAction(for: redBean.id)
        let restoreConfirmation = try XCTUnwrap(viewModel.alert, "上架確認可以出現")
        XCTAssertEqual(restoreConfirmation.productId, redBean.id)
        viewModel.alert = nil
        viewModel.confirmAlert(restoreConfirmation)
        XCTAssertFalse(redBean.isDisabled, "上架成功")
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert)

        // 下架（有交易只能下架）
        viewModel.handleDisableAction(for: daifuku.id)
        let disableConfirmation = try XCTUnwrap(viewModel.alert, "下架確認可以出現")
        viewModel.alert = nil
        viewModel.confirmAlert(disableConfirmation)
        XCTAssertTrue(daifuku.isDisabled, "下架成功")
    }

    // MARK: - 套餐刪除失敗：同樣等確認視窗關閉後才顯示

    func testFailedBundleDeleteShowsMessageAfterDialogClosesAndProductAlertStillPresents() async throws {
        let viewModel = try makeViewModel()
        let teaSet = try XCTUnwrap(viewModel.fixedBundles.first)
        // 場次在別處被刪除 → softDelete 找不到未刪除的場次而失敗
        event.deletedAt = Date()
        try context.save()

        viewModel.deleteBundle(teaSet.id)

        XCTAssertNil(viewModel.alert, "確認視窗按鈕動作裡不設 alert")
        XCTAssertEqual(viewModel.pendingResultMessage, String.localized("bundleSaveFailed"))

        // View：套餐刪除確認關閉 → alertDidDismiss
        viewModel.alertDidDismiss()
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
        XCTAssertNotNil(viewModel.alert, "視窗關閉後顯示失敗訊息")
        XCTAssertEqual(viewModel.alert?.message, String.localized("bundleSaveFailed"))
        await dismissAlert(viewModel)
        XCTAssertNil(viewModel.alert)

        // 之後商品刪除確認仍可出現
        event.deletedAt = nil
        try context.save()
        viewModel.handleDeleteAction(for: products["紅豆"]!.id)
        XCTAssertNotNil(viewModel.alert)
        XCTAssertEqual(viewModel.alert?.productId, products["紅豆"]!.id)
    }

    func testFailedBundleDisableShowsMessageDirectly() async throws {
        let viewModel = try makeViewModel()
        let teaSet = try XCTUnwrap(viewModel.fixedBundles.first)
        event.deletedAt = Date()
        try context.save()

        viewModel.setBundleDisabled(teaSet.id, true)
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)

        XCTAssertNotNil(viewModel.alert, "沒有開著的確認視窗，失敗訊息直接顯示")
        XCTAssertNil(viewModel.pendingResultMessage)
    }
}
