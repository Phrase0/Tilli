//
//  EventDataSourceQRCodeTests.swift
//  TilliTests
//
//  EventDataSource 載入收款碼（含已軟刪除的），只用來查名稱。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class EventDataSourceQRCodeTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var eventId: UUID!

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        eventId = UUID()
        event.id = eventId
        event.title = "測試場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        try context.save()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    private func makeDataSource(qrCodeRepository: QRCodeRepository?) -> EventDataSource {
        let event = EventRepository(container: container).fetchEvent(by: eventId)!
        let dataSource = EventDataSource(event: event)
        dataSource.attach(
            eventRepository: EventRepository(container: container),
            productRepository: ProductRepository(container: container),
            transactionRepository: TransactionRepository(container: container),
            inventoryChangeRepository: InventoryChangeRepository(container: container),
            bundleRepository: BundleRepository(container: container),
            qrCodeRepository: qrCodeRepository
        )
        return dataSource
    }

    func testQRCodesIncludeSoftDeletedOnesSoNamesStillResolve() throws {
        let repository = QRCodeRepository(container: container)
        let kept = try XCTUnwrap(repository.add(name: "LINE Pay", imageData: Data([1])))
        let removed = try XCTUnwrap(repository.add(name: "街口支付", imageData: Data([2])))
        XCTAssertTrue(repository.delete(removed.id))

        let dataSource = makeDataSource(qrCodeRepository: repository)

        XCTAssertEqual(dataSource.qrCodes.count, 2)
        XCTAssertEqual(dataSource.qrCodeName(for: kept.id), "LINE Pay")
        XCTAssertEqual(dataSource.qrCodeName(for: removed.id), "街口支付")
        XCTAssertNil(dataSource.qrCodeName(for: UUID()))
    }

    func testWithoutQRCodeRepositoryTheListIsEmpty() {
        let dataSource = makeDataSource(qrCodeRepository: nil)

        XCTAssertTrue(dataSource.qrCodes.isEmpty)
        XCTAssertNil(dataSource.qrCodeName(for: UUID()))
    }
}
