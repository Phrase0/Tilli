//
//  InventoryBundleDetailViewModelTests.swift
//  TilliTests
//
//  套餐詳細頁：成員依順序列出庫存、狀態（已下架／警告／可以賣）、下架與刪除失敗的提示時機。
//  （下架、刪除原本在管理商品頁 `InventoryDeletionFlowTests`，2026-12-07 改版搬到詳細頁）
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class InventoryBundleDetailViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var event: CDEventEntity!
    private var products: [String: CDProductEntity] = [:]
    private var teaSet: BundleModel!
    private var combo: BundleModel!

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
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = "甜點"
        category.isDisabled = false
        category.sortOrder = 0
        category.eventId = event.id
        for (index, (name, stock)) in [("大福", 10), ("抹茶", 0), ("紅豆", 5)].enumerated() {
            let product = CDProductEntity(context: context)
            product.id = UUID()
            product.eventId = event.id
            product.name = name
            product.price = 50
            product.stock = Int32(stock)
            product.categoryId = category.id
            product.isDisabled = false
            product.sortOrder = Int16(index)
            product.createdAt = Date()
            products[name] = product
        }
        teaSet = BundleModel.fixedMock(name: "下午茶套餐", price: 90, productIds: [products["紅豆"]!.id, products["大福"]!.id])
        combo = BundleModel.comboMock(name: "任選兩件", price: 90, count: 2,
                                      productIds: ["大福", "抹茶", "紅豆"].map { products[$0]!.id })
        event.insertBundles([teaSet, combo])
        try context.save()
    }

    override func tearDown() async throws {
        products = [:]
        teaSet = nil
        combo = nil
        event = nil
        container = nil
        try await super.tearDown()
    }

    private func makeViewModel(_ bundle: BundleModel) throws -> InventoryBundleDetailViewModel {
        let model = try XCTUnwrap(EventRepository(container: container).fetchEvent(by: event.id))
        let viewModel = InventoryBundleDetailViewModel(dataSource: EventDataSource.attached(model, container: container),
                                                       bundleId: bundle.id)
        viewModel.updateRepositories(bundleRepository: BundleRepository(container: container))
        return viewModel
    }

    private func drainMainQueue() async {
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        await fulfillment(of: [drained], timeout: 1)
    }

    func testMembersFollowProductOrderWithStock() throws {
        let viewModel = try makeViewModel(teaSet)

        XCTAssertEqual(viewModel.members.map(\.name), ["紅豆", "大福"], "依套餐成員的順序")
        XCTAssertEqual(viewModel.members.map(\.stockText),
                       [String.localized("inventoryChangePieceCount \(5)"), String.localized("inventoryChangePieceCount \(10)")])
    }

    func testStatusShowsWarningOrSellable() throws {
        let sellable = try makeViewModel(teaSet)
        XCTAssertEqual(sellable.statusText, String.localized("inventoryBundleSellable"))
        XCTAssertFalse(sellable.statusIsAlert)

        products["紅豆"]!.stock = 0
        try context.save()
        let soldOut = try makeViewModel(teaSet)
        XCTAssertTrue(soldOut.statusIsAlert, "成員缺貨要警告")
        XCTAssertNotEqual(soldOut.statusText, String.localized("inventoryBundleSellable"))

        XCTAssertEqual(try makeViewModel(combo).comboCountText, String.localized("bundleChooseCount \(2)"))
        XCTAssertNil(sellable.comboCountText, "套餐沒有任選幾個")
    }

    func testFailedDeleteShowsMessageAfterDialogCloses() async throws {
        let viewModel = try makeViewModel(teaSet)
        viewModel.handleDeleteAction()
        let confirmation = try XCTUnwrap(viewModel.alert)
        // 場次在別處被刪除 → softDelete 找不到未刪除的場次而失敗
        event.deletedAt = Date()
        try context.save()
        viewModel.alert = nil

        viewModel.confirmAlert(confirmation)

        XCTAssertNil(viewModel.alert, "確認視窗按鈕動作裡不設 alert")
        XCTAssertNotNil(viewModel.bundle)
        viewModel.alertDidDismiss()
        await drainMainQueue()
        XCTAssertEqual(viewModel.alert?.message, String.localized("bundleSaveFailed"), "視窗關閉後顯示失敗訊息")
    }

    func testFailedDisableShowsMessageDirectly() async throws {
        let viewModel = try makeViewModel(teaSet)
        event.deletedAt = Date()
        try context.save()

        viewModel.toggleDisabled()
        await drainMainQueue()

        XCTAssertEqual(viewModel.alert?.message, String.localized("bundleSaveFailed"), "沒有開著的確認視窗，失敗訊息直接顯示")
    }

    func testDisableAndDeleteUpdateTheBundle() throws {
        let viewModel = try makeViewModel(teaSet)

        viewModel.toggleDisabled()
        XCTAssertEqual(viewModel.bundle?.isDisabled, true)
        XCTAssertEqual(viewModel.statusText, String.localized("bundleMemberDisabledTag"))

        viewModel.handleDeleteAction()
        let confirmation = try XCTUnwrap(viewModel.alert)
        viewModel.alert = nil
        viewModel.confirmAlert(confirmation)
        XCTAssertNil(viewModel.bundle, "刪除後沒有套餐，畫面返回清單")
    }
}
