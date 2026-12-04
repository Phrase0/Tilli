//
//  CategoryDeletionImpactFreshnessTests.swift
//  TilliTests
//
//  編輯場次頁刪類別的確認視窗：套餐／組合從 Repository 讀最新的，
//  不用打開表單時帶進來的場次快照（管理商品頁刪商品時可能已連帶處理過套餐）。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class CategoryDeletionImpactFreshnessTests: XCTestCase {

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

    func testCategoryImpactIgnoresBundleAlreadyDeletedWithProduct() throws {
        // 場次列表在刪商品之前就載入好的場次（編輯場次頁從列表拿到的就是這份）
        let snapshot = try XCTUnwrap(EventRepository(container: container).fetchEvent(by: event.id))
        let categories = EventRepository(container: container).fetchCategories(forEventId: event.id)
        XCTAssertEqual(BundleRepository(container: container).fetchBundles(forEventId: event.id).count, 2)

        // 管理商品頁刪「大福」：套餐「下午茶套餐」一起刪除，組合「任選兩件」剩抹茶、紅豆
        let result = ProductRepository(container: container).deleteProduct(products["大福"]!.id)
        guard case .deleted = result else { return XCTFail("刪除失敗：\(result)") }

        let viewModel = AddEventViewModel(eventToEdit: snapshot, categories: categories)
        viewModel.updateDataManagers(
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        let impact = viewModel.deletionImpact(forCategoryId: category.id)

        XCTAssertEqual(impact.deletedBundles.map(\.name), [], "已經刪掉的套餐不應再列出")
        XCTAssertEqual(impact.deletedCombos.map(\.name), ["任選兩件"])
        XCTAssertEqual(impact.trimmedCombos.map(\.name), [])
    }
}
