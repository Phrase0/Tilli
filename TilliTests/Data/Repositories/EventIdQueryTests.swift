//
//  EventIdQueryTests.swift
//  TilliTests
//
//  場次底下的類別、商品一律用 eventId／categoryId 查（CoreData 沒有關聯）。
//

import XCTest
import CoreData
@testable import Tilli

final class EventIdQueryTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    private func makeEvent(title: String) -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = title
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        return event
    }

    @discardableResult
    private func makeCategory(_ name: String, eventId: UUID, sortOrder: Int16, deletedAt: Date? = nil) -> CDCategoryEntity {
        let category = CDCategoryEntity(context: context)
        category.id = UUID()
        category.name = name
        category.isDisabled = false
        category.eventId = eventId
        category.sortOrder = sortOrder
        category.deletedAt = deletedAt
        return category
    }

    @discardableResult
    private func makeProduct(_ name: String, category: CDCategoryEntity, deletedAt: Date? = nil) -> CDProductEntity {
        let product = CDProductEntity(context: context)
        product.id = UUID()
        product.name = name
        product.eventId = category.eventId!
        product.categoryId = category.id
        product.price = 30
        product.createdAt = Date()
        product.deletedAt = deletedAt
        return product
    }

    func testFetchCategoriesForEventIgnoresOtherEvents() throws {
        let nangang = makeEvent(title: "南港")
        let xinyi = makeEvent(title: "信義")
        makeCategory("甜點", eventId: nangang.id, sortOrder: 1)
        makeCategory("飲料", eventId: nangang.id, sortOrder: 0)
        makeCategory("已刪", eventId: nangang.id, sortOrder: 2, deletedAt: Date())
        makeCategory("別場", eventId: xinyi.id, sortOrder: 0)
        try context.save()

        let repository = EventRepository(container: container)

        XCTAssertEqual(repository.fetchCategories(forEventId: nangang.id).map(\.name), ["飲料", "甜點"],
                       "只取這個場次、未刪除的類別，依 sortOrder")
        XCTAssertEqual(Set(repository.fetchCategories(forEventId: nangang.id, includeDeleted: true).map(\.name)),
                       ["飲料", "甜點", "已刪"])
        XCTAssertEqual(try context.fetchCategories(forEventId: xinyi.id).map(\.name), ["別場"])
    }

    func testFetchProductEntitiesForEventIgnoresOtherEventsAndDeleted() throws {
        let nangang = makeEvent(title: "南港")
        let xinyi = makeEvent(title: "信義")
        let drinks = makeCategory("飲料", eventId: nangang.id, sortOrder: 0)
        let other = makeCategory("別場", eventId: xinyi.id, sortOrder: 0)
        makeProduct("紅茶", category: drinks)
        makeProduct("綠茶", category: drinks, deletedAt: Date())
        makeProduct("咖啡", category: other)
        try context.save()

        XCTAssertEqual(try context.fetchProductEntities(forEventId: nangang.id).map(\.name), ["紅茶"])
        XCTAssertEqual(Set(try context.fetchProductEntities(forEventId: nangang.id, includeDeleted: true).map(\.name)),
                       ["紅茶", "綠茶"])
        XCTAssertEqual(try context.fetchProductEntities(forCategoryId: other.id).map(\.name), ["咖啡"])
    }
}
