//
//  AddEventCategoryRepriceTests.swift
//  TilliTests
//
//  編輯場次存檔時：這次刪掉的類別影響到套餐／組合（一併刪除或組合少了品項），
//  而且場次共用中，就要提醒改價。停用類別、沒影響套餐、沒共用都不提醒。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class AddEventCategoryRepriceTests: XCTestCase {

    private let suiteName = "AddEventCategoryRepriceTests"
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var event: CDEventEntity!
    private var categoryIds: [String: UUID] = [:]

    override func setUp() async throws {
        try await super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        container = TestStore.makeInMemoryContainer()
        event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "常設攤"
        event.startDate = now
        event.createdAt = now
        event.currency = "TWD"
        event.dateType = EventDateType.permanent.rawValue

        var productIds: [String: UUID] = [:]
        let layout: [(String, [String])] = [("甜點", ["大福", "抹茶", "紅豆"]), ("飲料", ["紅茶"]), ("空類別", [])]
        for (order, (categoryName, names)) in layout.enumerated() {
            let category = CDCategoryEntity(context: context)
            category.id = UUID()
            category.name = categoryName
            category.isDisabled = false
            category.sortOrder = Int16(order)
            category.eventId = event.id
            categoryIds[categoryName] = category.id
            for (index, name) in names.enumerated() {
                let product = CDProductEntity(context: context)
                product.id = UUID()
                product.eventId = event.id
                product.name = name
                product.price = 50
                product.stock = 10
                product.categoryId = category.id
                product.isDisabled = false
                product.sortOrder = Int16(index)
                product.createdAt = now
                productIds[name] = product.id
            }
        }
        event.insertBundles([
            BundleModel.fixedMock(name: "下午茶套餐", price: 90, productIds: [productIds["大福"]!, productIds["抹茶"]!]),
            BundleModel.comboMock(name: "任選兩件", price: 90, count: 2,
                                  productIds: [productIds["紅豆"]!, productIds["紅茶"]!, productIds["抹茶"]!]),
        ])
        try context.save()
    }

    override func tearDown() async throws {
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        event = nil
        container = nil
        try await super.tearDown()
    }

    private func makeViewModel(shared: Bool = true) throws -> AddEventViewModel {
        let repository = EventRepository(container: container)
        let model = try XCTUnwrap(repository.fetchEvent(by: event.id))
        if shared { SharedEventRegistry.markShared(model.id, at: now, defaults: defaults) }
        let viewModel = AddEventViewModel(eventToEdit: model, categories: repository.fetchCategories(forEventId: event.id))
        viewModel.sharedDefaults = defaults
        viewModel.today = { self.now }
        viewModel.updateDataManagers(
            transactionDataManager: TransactionRepository(container: container),
            productRepository: ProductRepository(container: container),
            bundleRepository: BundleRepository(container: container)
        )
        return viewModel
    }

    func testDeletingCategoryUsedByBundleNeedsReminderWhenShared() throws {
        let viewModel = try makeViewModel()
        viewModel.categoryEditor.removeCategory(byId: categoryIds["甜點"]!)
        _ = viewModel.save()
        XCTAssertTrue(viewModel.showsRepriceReminder)
    }

    func testDeletingCategoryTrimmingComboNeedsReminderWhenShared() throws {
        let viewModel = try makeViewModel()
        viewModel.categoryEditor.removeCategory(byId: categoryIds["飲料"]!)
        _ = viewModel.save()
        XCTAssertTrue(viewModel.showsRepriceReminder, "組合少了紅茶")
    }

    func testDisablingCategoryNeedsNoReminder() throws {
        let viewModel = try makeViewModel()
        viewModel.categoryEditor.disableCategory(byId: categoryIds["甜點"]!)
        _ = viewModel.save()
        XCTAssertFalse(viewModel.showsRepriceReminder)
    }

    func testDeletingCategoryNeedsNoReminderWhenNotShared() throws {
        let viewModel = try makeViewModel(shared: false)
        viewModel.categoryEditor.removeCategory(byId: categoryIds["甜點"]!)
        _ = viewModel.save()
        XCTAssertFalse(viewModel.showsRepriceReminder)
    }

    func testDeletingUnusedCategoryNeedsNoReminder() throws {
        let viewModel = try makeViewModel()
        viewModel.categoryEditor.removeCategory(byId: categoryIds["空類別"]!)
        _ = viewModel.save()
        XCTAssertFalse(viewModel.showsRepriceReminder)
    }

    func testDeletingTwoCategoriesSharingACombo() throws {
        let viewModel = try makeViewModel()
        viewModel.categoryEditor.removeCategory(byId: categoryIds["飲料"]!)
        viewModel.categoryEditor.removeCategory(byId: categoryIds["空類別"]!)
        _ = viewModel.save()
        XCTAssertTrue(viewModel.showsRepriceReminder)
    }
}
