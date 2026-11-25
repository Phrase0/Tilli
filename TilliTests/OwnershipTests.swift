//
//  OwnershipTests.swift
//  TilliTests
//
//  場次擁有者（spec §9.2、§9.6、§9.7；§12.1 第 100、101、110–113、115–117 項）：
//  建立時記擁有者、不是擁有者時寫入被拒絕、換新手機、接手、刪除時還沒傳回的交易。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class OwnershipTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let me = UUID()
    private let other = UUID()
    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private var defaults: UserDefaults!
    private let suite = "OwnershipTests"

    override func setUp() {
        super.setUp()
        DeviceIdentity.override = me
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suite)
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        DeviceIdentity.override = nil
        UserDefaults().removePersistentDomain(forName: suite)
        // 這些測試會呼叫用 .standard 的入口，清掉留下的紀錄
        OwnershipLocalState.reset()
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    @discardableResult
    private func makeEvent(owner: UUID?, title: String = "南港") -> CDEventEntity {
        let e = CDEventEntity(context: context)
        e.id = UUID()
        e.title = title
        e.startDate = t0
        e.endDate = t0.addingTimeInterval(86_400)
        e.dateType = EventDateType.multi.rawValue
        e.createdAt = t0
        e.currency = "TWD"
        e.bundlesData = try? JSONEncoder().encode([BundleModel]())
        e.discountsData = try? JSONEncoder().encode([DiscountModel]())
        if let owner { e.ownership = Ownership(deviceId: owner, deviceName: "老闆", since: t0) }
        return e
    }

    @discardableResult
    private func makeProduct(in event: CDEventEntity, price: Decimal = 70) -> CDProductEntity {
        let c = CDCategoryEntity(context: context)
        c.id = UUID()
        c.name = "甜點"
        c.isDisabled = false
        c.sortOrder = 0
        c.event = event
        c.eventId = event.id
        let p = CDProductEntity(context: context)
        p.id = UUID()
        p.eventId = event.id
        p.name = "抹茶大福"
        p.price = NSDecimalNumber(decimal: price)
        p.categoryId = c.id
        p.category = c
        p.isDisabled = false
        p.sortOrder = 0
        p.stock = 0
        p.createdAt = t0
        return p
    }

    // MARK: - 100、101

    func testDeviceIdentityIsStable_101() {
        DeviceIdentity.override = nil
        XCTAssertEqual(DeviceIdentity.current, DeviceIdentity.current)
    }

    func testNewEventAndQRCodeOwnedByThisDevice_100() throws {
        let repository = EventRepository(container: container)
        let event = EventModel(title: "新場次", startDate: t0, endDate: nil, dateType: .single, categories: [],
                               createdAt: t0)
        repository.addEvent(event)
        let stored = try XCTUnwrap(try context.fetch(CDEventEntity.fetchRequest()).first)
        XCTAssertEqual(stored.ownerDeviceId, me)
        XCTAssertNotNil(stored.ownerSince)

        let qr = QRCodeRepository(container: container).add(name: "LINE Pay", imageData: Data([1]))
        XCTAssertEqual(qr.ownership.deviceId, me)
    }

    func testRecordsWithoutOwnerTreatedAsThisDevice_100() {
        XCTAssertTrue(Ownership().isOwned(by: me))
        XCTAssertTrue(makeEvent(owner: nil).ownership.isOwnedByThisDevice)
    }

    // MARK: - 115、116：不是擁有者時寫入被拒絕，排序只存這台

    func testWritesRejectedWhenNotOwner_115() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        let bundle = BundleModel.fixedMock(name: "套餐", productIds: [product.id])
        event.bundlesData = try JSONEncoder().encode([bundle])
        try context.save()

        let products = ProductRepository(container: container)
        var edited = product.toModel()
        edited.price = 99
        XCTAssertEqual(products.updateProduct(product.id, productModel: edited),
                       .failed(String.localized("ownershipReadOnlyFailure")))
        XCTAssertEqual(product.price.decimalValue, 70)
        if case .deleted = products.deleteProduct(product.id) { XCTFail("不是擁有者不能刪商品") }
        products.disableProduct(product.id)
        XCTAssertFalse(product.isDisabled)
        XCTAssertFalse(products.addProduct(to: product.categoryId,
                                           productModel: ProductModel.mock(categoryId: product.categoryId)))

        let events = EventRepository(container: container)
        var renamed = bundle
        renamed.name = "亂改"
        XCTAssertFalse(events.saveBundles([renamed], forEventId: event.id))
        var model = EventModel(entity: event)
        model.title = "亂改"
        events.updateEvent(model)
        XCTAssertEqual(event.title, "南港")
    }

    func testReorderAllowedAndRememberedWhenNotOwner_116() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        let b1 = BundleModel.fixedMock(name: "一", productIds: [product.id])
        let b2 = BundleModel.fixedMock(name: "二", productIds: [product.id])
        event.bundlesData = try JSONEncoder().encode([b1, b2])
        try context.save()

        var first = b2
        first.sortOrder = 0
        var second = b1
        second.sortOrder = 1
        XCTAssertTrue(EventRepository(container: container).saveBundles([second, first], forEventId: event.id))
        XCTAssertTrue(OwnershipLocalState.isLocallyOrdered(event.id))
    }

    func testOwnerReorderIsNotMarkedLocal() throws {
        let event = makeEvent(owner: me)
        let product = makeProduct(in: event)
        try context.save()
        XCTAssertTrue(ProductRepository(container: container).updateProductOrder([product.id]))
        XCTAssertFalse(OwnershipLocalState.isLocallyOrdered(event.id))
    }

    func testOtherDevicesQRCodeCannotBeEdited() throws {
        let repository = QRCodeRepository(container: container)
        var code = repository.add(name: "老闆的碼", imageData: Data([1]))
        let entity = try XCTUnwrap(try context.fetch(CDQRCodeEntity.fetchRequest()).first)
        entity.ownership = Ownership(deviceId: other, deviceName: "老闆", since: t0)
        try context.save()

        code.name = "亂改"
        repository.update(code)
        XCTAssertEqual(entity.name, "老闆的碼")
        XCTAssertFalse(QRCodeEditViewModel(code: QRCodeModel(entity: entity)).isEditable)
    }

    // MARK: - 111、112：換新手機

    func testHandOverGivesOwnedRecordsToTransferCode_111() throws {
        let mine = makeEvent(owner: me)
        let helperCopy = makeEvent(owner: other, title: "幫手場次")
        let qr = CDQRCodeEntity(context: context)
        qr.update(from: QRCodeModel(name: "碼", imageData: Data([1]), createdAt: t0), context: context)
        try context.save()
        let code = UUID()

        XCTAssertTrue(OwnershipTransfer.handOver(to: code, context: context, now: t0, defaults: defaults))

        XCTAssertEqual(mine.ownerDeviceId, code)
        XCTAssertNil(mine.ownerDeviceName, "顯示「已交給新手機」")
        XCTAssertEqual(qr.ownerDeviceId, code)
        XCTAssertEqual(helperCopy.ownerDeviceId, other, "別台的場次不動")
        XCTAssertEqual(OwnershipLocalState.claimableEventIds(defaults: defaults), [mine.id], "沒換成可以拿回來")
        XCTAssertEqual(EventModel(entity: mine).ownerLabel, String.localized("ownershipHandedOver"))
    }

    func testOverwriteWithTransferFileMakesThisDeviceOwner_112() throws {
        // 舊手機產生換機檔
        DeviceIdentity.override = other
        let source = TestStore.makeInMemoryContainer().viewContext
        let event = CDEventEntity(context: source)
        event.id = UUID()
        event.title = "南港"
        event.startDate = t0
        event.dateType = EventDateType.single.rawValue
        event.createdAt = t0
        event.currency = "TWD"
        try source.save()
        let code = UUID()
        let file = try BackupExporter.snapshot(scope: .full, context: source, deviceName: "舊手機",
                                               appVersion: "1", now: t0, transferCode: code)
        XCTAssertEqual(file.events.first?.owner.deviceId, code)

        // 新手機覆蓋
        DeviceIdentity.override = me
        let now = t0.addingTimeInterval(100)
        try BackupImporter.overwrite(with: file, context: context, now: now, defaults: defaults)

        let stored = try XCTUnwrap(try context.fetch(CDEventEntity.fetchRequest()).first)
        XCTAssertEqual(stored.ownerDeviceId, me)
        XCTAssertEqual(stored.ownerSince, now)
        XCTAssertTrue(OwnershipLocalState.claimableEventIds(defaults: defaults).isEmpty)
    }

    /// 113：一般備份覆蓋後，別台擁有的場次可以接手；接手後擁有者換成這台
    func testOverwriteWithNormalBackupMakesOthersClaimable_113() throws {
        DeviceIdentity.override = other
        let source = TestStore.makeInMemoryContainer().viewContext
        let event = CDEventEntity(context: source)
        event.id = UUID()
        event.title = "南港"
        event.startDate = t0
        event.dateType = EventDateType.single.rawValue
        event.createdAt = t0
        event.currency = "TWD"
        try source.save()
        let file = try BackupExporter.snapshot(scope: .full, context: source, deviceName: "舊手機",
                                               appVersion: "1", now: t0)

        DeviceIdentity.override = me
        try BackupImporter.overwrite(with: file, context: context, now: t0, defaults: defaults)
        XCTAssertEqual(OwnershipLocalState.claimableEventIds(defaults: defaults), [event.id])

        let repository = EventRepository(container: container)
        XCTAssertTrue(repository.claimOwnership(eventIds: [event.id], now: t0.addingTimeInterval(50), defaults: defaults))
        let stored = try XCTUnwrap(try context.fetch(CDEventEntity.fetchRequest()).first)
        XCTAssertEqual(stored.ownerDeviceId, me)
        XCTAssertTrue(OwnershipLocalState.claimableEventIds(defaults: defaults).isEmpty)
    }

    /// 113：場次檔合併來的（幫手）不能接手
    func testMergedEventIsNotClaimable_113() throws {
        DeviceIdentity.override = other
        let source = TestStore.makeInMemoryContainer().viewContext
        let event = CDEventEntity(context: source)
        event.id = UUID()
        event.title = "南港"
        event.startDate = t0
        event.dateType = EventDateType.single.rawValue
        event.createdAt = t0
        event.currency = "TWD"
        try source.save()
        let file = try BackupExporter.snapshot(scope: .event(event.id), context: source, deviceName: "老闆",
                                               appVersion: "1", now: t0)

        DeviceIdentity.override = me
        _ = try BackupImporter.mergeEvent(with: file, eventId: event.id, incomingQRCodeIds: [], context: context,
                                          now: t0, defaults: defaults)
        let vm = EventsViewModel(defaults: defaults)
        vm.updateDataManagers(eventRepository: EventRepository(container: container),
                              transactionDataManager: TransactionRepository(container: container),
                              productRepository: ProductRepository(container: container))
        vm.load()
        let model = try XCTUnwrap(vm.events.first)
        XCTAssertFalse(model.isOwnedByThisDevice)
        XCTAssertFalse(vm.canClaim(model))
        XCTAssertNil(vm.claimBanner)
        XCTAssertEqual(model.ownerLabel, String.localized("ownershipFrom \("老闆")"))
    }

    // MARK: - 117

    func testUnsentTransactionCountSinceLastShare_117() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        func sale(at seconds: TimeInterval) {
            let item = SummaryItemModel.mock(productId: product.id, name: "抹茶大福", price: 70,
                                             categoryId: product.categoryId, quantity: 1,
                                             timestamp: t0.addingTimeInterval(seconds))
            let tx = CDTransactionEntity(context: context)
            tx.update(from: TransactionModel.mock(eventId: event.id, eventTitle: "南港", items: [item],
                                                  totalAmount: 70, timestamp: t0.addingTimeInterval(seconds)),
                      context: context)
            tx.event = event
        }
        sale(at: 10)
        sale(at: 30)
        try context.save()
        SharedEventRegistry.markShared(event.id, at: t0.addingTimeInterval(20), defaults: defaults)

        let vm = EventsViewModel(defaults: defaults)
        vm.updateDataManagers(eventRepository: EventRepository(container: container),
                              transactionDataManager: TransactionRepository(container: container),
                              productRepository: ProductRepository(container: container))
        vm.load()
        let model = try XCTUnwrap(vm.events.first)
        XCTAssertEqual(vm.unsentTransactionCount(for: model), 1)
        XCTAssertTrue(vm.deleteMessage(for: model).contains(String.localized("ownershipUnsentTransactions \(1) \("老闆")")))
    }
}
