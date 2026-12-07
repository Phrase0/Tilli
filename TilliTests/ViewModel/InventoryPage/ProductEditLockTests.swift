//
//  ProductEditLockTests.swift
//  TilliTests
//
//  有交易的商品：名稱、類別維持原值，價格照表單更新；編輯表單不改庫存。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class ProductEditLockTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var event: CDEventEntity!
    private var dessert: CDCategoryEntity!
    private var drink: CDCategoryEntity!
    private var daifuku: CDProductEntity!

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        dessert = makeCategory("甜點", sortOrder: 0)
        drink = makeCategory("飲料", sortOrder: 1)
        daifuku = CDProductEntity(context: context)
        daifuku.id = UUID()
        daifuku.eventId = event.id
        daifuku.name = "大福"
        daifuku.price = 50
        daifuku.stock = 10
        daifuku.categoryId = dessert.id
        daifuku.isDisabled = false
        daifuku.sortOrder = 0
        daifuku.createdAt = Date()
    }

    override func tearDown() {
        daifuku = nil
        drink = nil
        dessert = nil
        event = nil
        container = nil
        super.tearDown()
    }

    private func makeCategory(_ name: String, sortOrder: Int16) -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.isDisabled = false
        category.sortOrder = sortOrder
        category.eventId = event.id
        return category
    }

    private func sellDaifuku() {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = 50
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date()
        transaction.items = [.mock(productId: daifuku.id, categoryId: dessert.id, quantity: 1)]
    }

    /// 開啟編輯表單，把名稱、價格、類別都改掉
    private func editEverything() throws -> AddNewProductViewModel {
        try context.save()
        let dataSource = EventDataSource.attached(event.toModel(), container: container)
        let viewModel = AddNewProductViewModel(event: dataSource.event,
                                               categories: dataSource.categories,
                                               products: dataSource.products,
                                               transactionIndex: dataSource.transactionIndex,
                                               productToEdit: daifuku.toModel())
        viewModel.name = "改名大福"
        viewModel.price = "70"
        viewModel.selectedCategoryID = drink.id
        return viewModel
    }

    func testSoldProductKeepsNameAndCategoryButTakesNewPrice() throws {
        sellDaifuku()
        let viewModel = try editEverything()

        XCTAssertTrue(viewModel.isNameAndCategoryLocked)
        let saved = try XCTUnwrap(viewModel.createProductIfValid())

        XCTAssertEqual(saved.price, 70, "有交易也能改價格")
        XCTAssertEqual(saved.name, "大福", "名稱維持")
        XCTAssertEqual(saved.categoryId, dessert.id, "類別維持")
    }

    func testUnsoldProductTakesAllEdits() throws {
        let viewModel = try editEverything()

        XCTAssertFalse(viewModel.isNameAndCategoryLocked)
        let saved = try XCTUnwrap(viewModel.createProductIfValid())

        XCTAssertEqual(saved.price, 70)
        XCTAssertEqual(saved.name, "改名大福")
        XCTAssertEqual(saved.categoryId, drink.id)
    }

    func testSoldProductPriceChangeIsSaved() throws {
        sellDaifuku()
        let viewModel = try editEverything()

        XCTAssertTrue(viewModel.save(using: ProductRepository(container: container)))

        XCTAssertEqual(daifuku.price, 70)
        XCTAssertEqual(daifuku.name, "大福")
        XCTAssertEqual(daifuku.categoryId, dessert.id)
    }

    /// 編輯表單沒有庫存欄：存檔時庫存用原本的值、不記異動
    func testEditingProductKeepsStockAndRecordsNoChange() throws {
        let viewModel = try editEverything()
        let changesBefore = try context.count(for: CDInventoryChangeEntity.fetchRequest())

        XCTAssertTrue(viewModel.save(using: ProductRepository(container: container)))

        XCTAssertEqual(daifuku.stock, 10)
        XCTAssertEqual(try context.count(for: CDInventoryChangeEntity.fetchRequest()), changesBefore)
    }
}
