//
//  StockAdjustmentViewModelTests.swift
//  TilliTests
//
//  調整庫存面板存檔：商品庫存與一筆異動同一次存檔（經 `ProductRepository.updateProduct(stockChange:)`）；
//  不能存或不是這台的場次時什麼都不寫。
//

import XCTest
import CoreData
import UIKit
@testable import Tilli

@MainActor
final class StockAdjustmentViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var event: CDEventEntity!
    private var product: CDProductEntity!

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
        product = CDProductEntity(context: context)
        product.id = UUID()
        product.eventId = event.id
        product.name = "大福"
        product.price = 50
        product.stock = 10
        product.categoryId = category.id
        product.isDisabled = false
        product.sortOrder = 0
        product.createdAt = Date()
        try context.save()
    }

    override func tearDown() async throws {
        product = nil
        event = nil
        container = nil
        try await super.tearDown()
    }

    private func changeCount() throws -> Int {
        try context.count(for: CDInventoryChangeEntity.fetchRequest())
    }

    func testSavingWritesStockAndOneChangeTogether() throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let viewModel = StockAdjustmentViewModel(product: product.toModel(), today: { time })
        for _ in 0..<5 { viewModel.editor.increment() }

        XCTAssertTrue(viewModel.save(using: ProductRepository(container: container)))

        context.refreshAllObjects()
        XCTAssertEqual(product.stock, 15)
        let changes = try context.fetch(CDInventoryChangeEntity.fetchRequest()).map { $0.toModel() }
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.change, 5)
        XCTAssertEqual(changes.first?.reason, .purchase)
        XCTAssertEqual(changes.first?.productId, product.id)
        XCTAssertNil(viewModel.saveFailedMessage)
    }

    func testSaveRefusedWhenNotSavable() throws {
        let viewModel = StockAdjustmentViewModel(product: product.toModel())

        XCTAssertFalse(viewModel.save(using: ProductRepository(container: container)))

        context.refreshAllObjects()
        XCTAssertEqual(product.stock, 10)
        XCTAssertEqual(try changeCount(), 0)
    }

    func testNotOwnerCannotSave() throws {
        event.ownership = Ownership(deviceId: UUID(), deviceName: "老闆", since: Date())
        try context.save()
        let viewModel = StockAdjustmentViewModel(product: product.toModel())
        viewModel.editor.decrement()

        XCTAssertFalse(viewModel.save(using: ProductRepository(container: container)))

        XCTAssertNotNil(viewModel.saveFailedMessage)
        context.refreshAllObjects()
        XCTAssertEqual(product.stock, 10)
        XCTAssertEqual(try changeCount(), 0)
    }

    func testPreviewShowsBeforeAndAfter() {
        let viewModel = StockAdjustmentViewModel(product: product.toModel())
        viewModel.editor.decrement()
        XCTAssertEqual(viewModel.previewText, String.localized("stockAdjustPreview \(10) \(9)"))
        XCTAssertNil(viewModel.hintText)
    }

    func testHintShowsOversoldFirst() {
        let viewModel = StockAdjustmentViewModel(product: .mock(stock: -3))
        XCTAssertEqual(viewModel.hintText, String.localized("stockAdjustOversoldHint \(3)"))
        viewModel.editor.setDeltaMagnitude("1")
        XCTAssertEqual(viewModel.hintText, String.localized("stockAdjustOversoldHint \(3)"), "調整後仍是負數，提示超賣")
    }

    func testHintShowsMaxDecreaseWhenBeyondStock() {
        let viewModel = StockAdjustmentViewModel(product: product.toModel())
        viewModel.editor.toggleSign()
        viewModel.editor.setDeltaMagnitude("15")
        XCTAssertEqual(viewModel.hintText, String.localized("stockAdjustMaxDecrease \(10)"))
        viewModel.editor.setDeltaMagnitude("10")
        XCTAssertNil(viewModel.hintText)
    }

    func testHeaderShowsCurrentStockAndThumbnail() throws {
        let withoutImage = StockAdjustmentViewModel(product: .mock(stock: -3))
        XCTAssertEqual(withoutImage.currentStockText, "-3")
        XCTAssertTrue(withoutImage.isCurrentStockNegative, "超賣的現有庫存用紅字")
        XCTAssertNil(withoutImage.thumbnail)

        var withImage = ProductModel.mock(stock: 5)
        withImage.imageData = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).pngData { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        let viewModel = StockAdjustmentViewModel(product: withImage)
        XCTAssertEqual(viewModel.currentStockText, "5")
        XCTAssertFalse(viewModel.isCurrentStockNegative)
        XCTAssertNotNil(viewModel.thumbnail)
    }
}
