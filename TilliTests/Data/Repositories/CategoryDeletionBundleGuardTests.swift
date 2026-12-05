//
//  CategoryDeletionBundleGuardTests.swift
//  TilliTests
//
//  刪除類別會連帶刪除（軟刪除）底下商品；類別內有商品被套餐／組合引用時，
//  確認視窗先列出影響，確認後套餐一併刪除、組合拿掉候選（不足 N 時一併刪除），同一次存檔。
//

import XCTest
import CoreData
@testable import Tilli

final class CategoryDeletionBundleGuardTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var repository: EventRepository!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        repository = EventRepository(container: container)
    }

    override func tearDown() {
        repository = nil
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures（直接建 entity，避開 repository 的 Auth 依賴）

    private func makeEvent(bundles: [BundleModel]) throws -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        event.insertBundles(bundles)
        return event
    }

    private func makeCategory(name: String, in event: CDEventEntity) -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.isDisabled = false
        category.sortOrder = 0
        category.eventId = event.id
        return category
    }

    @discardableResult
    private func makeProduct(id: UUID = UUID(), in category: CDCategoryEntity, event: CDEventEntity) -> CDProductEntity {
        let product = CDProductEntity(context: context)
        product.id = id
        product.eventId = event.id
        product.name = "測試商品"
        product.price = NSDecimalNumber(value: 100)
        product.stock = 10
        product.categoryId = category.id
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = Date()
        product.categoryId = category.id
        return product
    }

    /// 未刪除（`deletedAt == nil`）的筆數
    private func count<T: NSManagedObject>(_ type: T.Type, id: UUID) throws -> Int {
        let request = NSFetchRequest<T>(entityName: String(describing: type))
        request.predicate = SoftDelete.and(NSPredicate(format: "id == %@", id as CVarArg))
        return try context.count(for: request)
    }

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// 「甜點」底下的大福被雙拼套餐引用、也是組合「任選 2 件」（大福、紅茶、綠茶）的候選；
    /// 「飲料」底下的紅茶、綠茶沒有被套餐引用
    private struct Fixture {
        let event: CDEventEntity
        let dessert: CDCategoryEntity
        let drink: CDCategoryEntity
        let daifukuId: UUID
        let teaSet: BundleModel
        let combo: BundleModel
    }

    private func makeFixture() throws -> Fixture {
        let daifukuId = UUID()
        let blackTeaId = UUID()
        let greenTeaId = UUID()
        let teaSet = BundleModel.fixedMock(name: "雙拼套餐", price: 150, productIds: [daifukuId, UUID()])
        let combo = BundleModel.comboMock(name: "任選 2 件", price: 150, count: 2, productIds: [daifukuId, blackTeaId, greenTeaId])
        let event = try makeEvent(bundles: [teaSet, combo])
        let dessert = makeCategory(name: "甜點", in: event)
        makeProduct(id: daifukuId, in: dessert, event: event)
        let drink = makeCategory(name: "飲料", in: event)
        makeProduct(id: blackTeaId, in: drink, event: event)
        makeProduct(id: greenTeaId, in: drink, event: event)
        try context.save()
        return Fixture(event: event, dessert: dessert, drink: drink, daifukuId: daifukuId, teaSet: teaSet, combo: combo)
    }

    private func makeTransaction(in event: CDEventEntity, productId: UUID, categoryId: UUID) {
        let transaction = CDTransactionEntity(context: context)
        transaction.id = UUID()
        transaction.eventId = event.id
        transaction.eventTitle = event.title
        transaction.currency = "TWD"
        transaction.totalAmount = NSDecimalNumber(value: 100)
        transaction.paymentMethod = PaymentMethod.cash.rawValue
        transaction.timestamp = Date()
        transaction.items = [.mock(productId: productId, categoryId: categoryId, quantity: 1)]
        transaction.eventId = event.id
    }

    /// 擁有者沒賣過時刪了大福，幫手賣過的交易之後才合併進來：大福維持刪除，但有交易
    private func markDeletedByOwnerBeforeSalesArrived(_ fixture: Fixture) {
        let daifuku = (try? context.fetchProductEntities(forCategoryId: fixture.dessert.id))?.first { $0.id == fixture.daifukuId }
        daifuku?.deletedAt = now
        try? context.save()
    }

    // MARK: - Repository：移除類別連帶處理套餐／組合

    func testRemoveCategoryCascadesToBundles() throws {
        let fixture = try makeFixture()
        let dessertId = fixture.dessert.id
        let categories = repository.fetchCategories(forEventId: fixture.event.id).filter { $0.id != dessertId }

        XCTAssertTrue(repository.updateEvent(fixture.event.toModel(), categories: categories, now: now))
        XCTAssertFalse(context.hasChanges, "類別、商品、套餐同一次存檔")
        XCTAssertEqual(try count(CDCategoryEntity.self, id: dessertId), 0, "類別刪除")
        XCTAssertEqual(try count(CDProductEntity.self, id: fixture.daifukuId), 0, "類別內商品刪除")
        let stored = Dictionary(uniqueKeysWithValues: (try fixture.event.storedBundles()).map { ($0.id, $0) })
        XCTAssertNil(stored[fixture.teaSet.id], "套餐一併刪除")
        XCTAssertNotNil(stored[fixture.combo.id], "組合候選仍足夠，保留")
        XCTAssertEqual(stored[fixture.combo.id]?.productIds, Array(fixture.combo.productIds.dropFirst()))
    }

    func testCategoryWithSoldProductStillBlocked() throws {
        let fixture = try makeFixture()
        let dessertId = fixture.dessert.id
        makeTransaction(in: fixture.event, productId: fixture.daifukuId, categoryId: dessertId)
        try context.save()
        let categories = repository.fetchCategories(forEventId: fixture.event.id).filter { $0.id != dessertId }

        XCTAssertTrue(repository.updateEvent(fixture.event.toModel(), categories: categories, now: now))
        XCTAssertEqual(try count(CDCategoryEntity.self, id: dessertId), 1, "底下還有賣過的商品就擋住")
        XCTAssertEqual(try count(CDProductEntity.self, id: fixture.daifukuId), 1)
        XCTAssertEqual(Set(try fixture.event.storedBundles()), [fixture.teaSet, fixture.combo], "套餐不動")
    }

    func testCategoryWithDisabledSoldProductStillBlocked() throws {
        let fixture = try makeFixture()
        let dessertId = fixture.dessert.id
        makeTransaction(in: fixture.event, productId: fixture.daifukuId, categoryId: dessertId)
        let daifuku = try XCTUnwrap(try context.fetchProductEntities(forCategoryId: fixture.dessert.id).first)
        daifuku.isDisabled = true
        try context.save()
        let categories = repository.fetchCategories(forEventId: fixture.event.id).filter { $0.id != dessertId }

        XCTAssertTrue(repository.updateEvent(fixture.event.toModel(), categories: categories, now: now))
        XCTAssertEqual(try count(CDCategoryEntity.self, id: dessertId), 1, "下架的商品還在，照樣擋住")
    }

    func testCategoryWhoseSoldProductsWereDeletedCanBeDeleted() throws {
        let fixture = try makeFixture()
        let dessertId = fixture.dessert.id
        makeTransaction(in: fixture.event, productId: fixture.daifukuId, categoryId: dessertId)
        try context.save()
        markDeletedByOwnerBeforeSalesArrived(fixture)
        let categories = repository.fetchCategories(forEventId: fixture.event.id).filter { $0.id != dessertId }

        XCTAssertTrue(repository.updateEvent(fixture.event.toModel(), categories: categories, now: now))
        XCTAssertEqual(try count(CDCategoryEntity.self, id: dessertId), 0, "賣過的商品已刪除，類別可以刪")
        XCTAssertEqual(TransactionRepository(container: container).fetchTransactions(forEventId: fixture.event.id).count, 1,
                       "交易還在")
    }

    // MARK: - 設定頁：確認視窗先列出影響

    private func makeViewModel(for fixture: Fixture) -> AddEventViewModel {
        let viewModel = AddEventViewModel(eventToEdit: fixture.event.toModel(),
                                          categories: repository.fetchCategories(forEventId: fixture.event.id))
        viewModel.updateDataManagers(
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        return viewModel
    }

    func testDeleteActionOnCategoryUsedByBundleListsImpactInConfirmation() throws {
        let fixture = try makeFixture()
        let viewModel = makeViewModel(for: fixture)
        let category = try XCTUnwrap(viewModel.categoryEditor.categories.first { $0.id == fixture.dessert.id })

        viewModel.handleDeleteAction(for: category)

        let confirmation = try XCTUnwrap(viewModel.alert)
        XCTAssertEqual(confirmation.categoryId, category.id, "是刪除確認，不是拒絕")
        let message = confirmation.message ?? ""
        XCTAssertTrue(message.contains("雙拼套餐"), message)
        XCTAssertTrue(message.contains("任選 2 件"), message)
        XCTAssertTrue(confirmation.title?.contains("甜點") == true, "\(String(describing: confirmation.title))")

        viewModel.alert = nil
        viewModel.confirmAlert(confirmation)
        XCTAssertFalse(viewModel.categoryEditor.categories.contains { $0.id == category.id }, "確認後移除類別")
        XCTAssertNil(viewModel.alert, "確認後不再顯示確認視窗")
    }

    func testDeleteActionCountsCategoriesAlreadyRemovedInThisForm() throws {
        // 先刪「飲料」（組合拿掉紅茶、綠茶 → 只剩大福，不足 2，組合一併刪除），
        // 再刪「甜點」時組合已不在，不該再列一次
        let fixture = try makeFixture()
        let viewModel = makeViewModel(for: fixture)
        let drink = try XCTUnwrap(viewModel.categoryEditor.categories.first { $0.id == fixture.drink.id })
        viewModel.handleDeleteAction(for: drink)
        let drinkConfirmation = try XCTUnwrap(viewModel.alert)
        XCTAssertTrue(drinkConfirmation.message?.contains("任選 2 件") == true, drinkConfirmation.message ?? "")
        viewModel.alert = nil
        viewModel.confirmAlert(drinkConfirmation)

        let dessert = try XCTUnwrap(viewModel.categoryEditor.categories.first { $0.id == fixture.dessert.id })
        viewModel.handleDeleteAction(for: dessert)

        let message = viewModel.alert?.message ?? ""
        XCTAssertTrue(message.contains("雙拼套餐"), message)
        XCTAssertFalse(message.contains("任選 2 件"), message)
    }

    func testCanDeleteCategoryOnlyWhenNoRemainingProductWasSold() throws {
        let fixture = try makeFixture()
        makeTransaction(in: fixture.event, productId: fixture.daifukuId, categoryId: fixture.dessert.id)
        try context.save()

        let viewModel = makeViewModel(for: fixture)
        XCTAssertFalse(viewModel.canDeleteCategory(fixture.dessert.id), "大福賣過 → 只能停用")
        XCTAssertTrue(viewModel.canDeleteCategory(fixture.drink.id), "飲料沒賣過 → 刪除、停用都可以")

        markDeletedByOwnerBeforeSalesArrived(fixture)
        XCTAssertTrue(makeViewModel(for: fixture).canDeleteCategory(fixture.dessert.id), "賣過的商品已刪除，類別可以刪")
    }

    func testDeleteActionOnUnreferencedCategoryKeepsPlainConfirmation() throws {
        let fixture = try makeFixture()
        // 把套餐、組合都清掉，飲料就沒有被引用
        try fixture.event.removeAllBundles()
        try context.save()
        let viewModel = makeViewModel(for: fixture)
        let category = try XCTUnwrap(viewModel.categoryEditor.categories.first { $0.id == fixture.drink.id })

        viewModel.handleDeleteAction(for: category)

        XCTAssertEqual(viewModel.alert?.categoryId, category.id, "有商品 → 照舊跳刪除確認")
        XCTAssertNil(viewModel.alert?.title, "沒有被引用時維持原本的標題")
        XCTAssertEqual(viewModel.alert?.message, String.localized("addEventCategoryHasProducts"))
    }
}
