//
//  OwnershipTests.swift
//  TilliTests
//
//  場次擁有者：
//  建立時記擁有者、不是擁有者時寫入被拒絕、整個 App 的備份綁 Apple ID 與還原後延續、刪除時還沒傳回的交易。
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
        c.eventId = event.id
        c.eventId = event.id
        let p = CDProductEntity(context: context)
        p.id = UUID()
        p.eventId = event.id
        p.name = "抹茶大福"
        p.price = NSDecimalNumber(decimal: price)
        p.categoryId = c.id
        p.categoryId = c.id
        p.isDisabled = false
        p.sortOrder = 0
        p.stock = 0
        p.createdAt = t0
        return p
    }

    // MARK: - 建立時記擁有者

    func testNewEventAndQRCodeOwnedByThisDevice() throws {
        let repository = EventRepository(container: container)
        let event = EventModel(title: "新場次", startDate: t0, endDate: nil, dateType: .single,
                               createdAt: t0)
        XCTAssertTrue(repository.addEvent(event))
        let stored = try XCTUnwrap(try context.fetch(CDEventEntity.fetchRequest()).first)
        XCTAssertEqual(stored.ownerDeviceId, me)
        XCTAssertNotNil(stored.ownerSince)

        let qr = try XCTUnwrap(QRCodeRepository(container: container).add(name: "LINE Pay", imageData: Data([1])))
        XCTAssertEqual(qr.ownership.deviceId, me)
    }

    func testRecordsWithoutOwnerTreatedAsThisDevice() {
        XCTAssertTrue(Ownership().isOwned(by: me))
        XCTAssertTrue(makeEvent(owner: nil).ownership.isOwnedByThisDevice)
    }

    // MARK: - 不是擁有者時寫入被拒絕，排序只存這台

    func testWritesRejectedWhenNotOwner() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        let bundle = BundleModel.fixedMock(name: "套餐", productIds: [product.id])
        event.insertBundles([bundle])
        try context.save()

        let products = ProductRepository(container: container)
        var edited = product.toModel()
        edited.price = 99
        XCTAssertEqual(products.updateProduct(product.id, productModel: edited),
                       .failed(String.localized("ownershipReadOnlyFailure")))
        XCTAssertEqual(product.price.decimalValue, 70)
        if case .deleted = products.deleteProduct(product.id) { XCTFail("不是擁有者不能刪商品") }
        XCTAssertFalse(products.disableProduct(product.id))
        XCTAssertFalse(product.isDisabled)
        XCTAssertFalse(products.addProduct(to: product.categoryId,
                                           productModel: ProductModel.mock(categoryId: product.categoryId)))

        let events = EventRepository(container: container)
        var renamed = bundle
        renamed.name = "亂改"
        XCTAssertFalse(BundleRepository(container: container).save([renamed], forEventId: event.id))
        var model = event.toModel()
        model.title = "亂改"
        XCTAssertFalse(events.updateEvent(model, categories: events.fetchCategories(forEventId: event.id)))
        XCTAssertEqual(event.title, "南港")
    }

    func testReorderAllowedAndRememberedWhenNotOwner() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        let b1 = BundleModel.fixedMock(name: "一", productIds: [product.id])
        let b2 = BundleModel.fixedMock(name: "二", productIds: [product.id])
        event.insertBundles([b1, b2])
        try context.save()

        var first = b2
        first.sortOrder = 0
        var second = b1
        second.sortOrder = 1
        XCTAssertTrue(BundleRepository(container: container).save([second, first], forEventId: event.id))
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
        var code = try XCTUnwrap(repository.add(name: "老闆的碼", imageData: Data([1])))
        let entity = try XCTUnwrap(try context.fetch(CDQRCodeEntity.fetchRequest()).first)
        entity.ownership = Ownership(deviceId: other, deviceName: "老闆", since: t0)
        try context.save()

        code.name = "亂改"
        XCTAssertFalse(repository.update(code))
        XCTAssertEqual(entity.name, "老闆的碼")
        XCTAssertFalse(QRCodeEditViewModel(code: entity.toModel()).isEditable)
    }

    // MARK: - 整個 App 的備份綁 Apple ID，還原就是那台手機

    /// 舊手機（other）擁有「南港」與收款碼；匯出整個 App
    private func exportOldPhoneBackup(accountCode: UUID?) throws -> (file: BackupSnapshot, eventId: UUID) {
        DeviceIdentity.override = other
        let account = AccountIdentity.override
        let source = TestStore.makeInMemoryContainer().viewContext
        AccountIdentity.override = account
        let e = CDEventEntity(context: source)
        e.id = UUID()
        e.title = "南港"
        e.startDate = t0
        e.dateType = EventDateType.single.rawValue
        e.createdAt = t0
        e.currency = "TWD"
        e.ownership = Ownership(deviceId: other, deviceName: "舊手機", since: t0)
        let qr = CDQRCodeEntity.make(from: QRCodeModel(name: "碼", imageData: Data([1]), createdAt: t0), in: source)
        qr.ownership = Ownership(deviceId: other, deviceName: "舊手機", since: t0)
        try source.save()
        let file = try BackupExporter.snapshot(scope: .full, context: source, deviceName: "舊手機",
                                               appVersion: "1", now: t0, accountCode: accountCode)
        DeviceIdentity.override = me
        return (file, e.id)
    }

    private func storedEvent(_ id: UUID) throws -> CDEventEntity {
        let request = CDEventEntity.fetchRequest()
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        return try XCTUnwrap(try context.fetch(request).first)
    }

    func testDeviceIdentityStoredInDefaultsAndAdoptedOnRestore() {
        DeviceIdentity.override = nil
        defer { DeviceIdentity.override = me }
        let first = DeviceIdentity.current(defaults: defaults)
        XCTAssertEqual(DeviceIdentity.current(defaults: defaults), first, "第一次產生後固定")
        DeviceIdentity.adopt(other, defaults: defaults)
        XCTAssertEqual(DeviceIdentity.current(defaults: defaults), other)
    }

    func testFullRestoreBecomesSourceDevice() throws {
        let account = UUID()
        AccountIdentity.override = [account]
        defer { AccountIdentity.override = [] }
        let (file, eventId) = try exportOldPhoneBackup(accountCode: account)

        try BackupImporter.overwrite(with: file, context: context, now: t0, defaults: defaults)

        XCTAssertEqual(DeviceIdentity.current, other, "這台變成備份那台")
        XCTAssertTrue(try storedEvent(eventId).ownership.isOwnedByThisDevice, "不用回答問題就能改")
        let qr = try XCTUnwrap(try context.fetch(CDQRCodeEntity.fetchRequest()).first)
        XCTAssertTrue(qr.ownership.isOwnedByThisDevice)
    }

    func testFullRestoreRefusedUnlessSameAppleID() throws {
        let cases: [(file: UUID?, here: Set<UUID>, expected: RestoreCheck)] = [
            (UUID(), [UUID()], .differentAccount),
            (UUID(), [], .thisDeviceUnverified),
            (nil, [UUID()], .sourceHasNoAccount),
        ]
        defer { AccountIdentity.override = [] }
        let mine = makeEvent(owner: me, title: "我的場次")
        try context.save()
        for c in cases {
            AccountIdentity.override = c.here
            let (file, _) = try exportOldPhoneBackup(accountCode: c.file)
            XCTAssertThrowsError(try BackupImporter.overwrite(with: file, context: context, now: t0, defaults: defaults)) {
                XCTAssertEqual($0 as? BackupError, .restoreNotAllowed(c.expected))
            }
            XCTAssertEqual(DeviceIdentity.current, me, "裝置 ID 不變")
            XCTAssertEqual(try context.fetch(CDEventEntity.fetchRequest()).map(\.title), [mine.title], "什麼都不寫")
        }
    }

    /// 這台自己匯出的備份（例如還原前備份）沒有帳號代碼也能還原
    func testOwnBackupRestorableWithoutAccount() throws {
        _ = makeEvent(owner: me)
        try context.save()
        let file = try BackupExporter.snapshot(scope: .full, context: context, deviceName: "我",
                                               appVersion: "1", now: t0, accountCode: nil)
        XCTAssertNoThrow(try BackupImporter.overwrite(with: file, context: context, now: t0, defaults: defaults))
    }

    /// 單一場次覆蓋：這台已有這個場次時，擁有者維持這台記的（管理權固定，114）
    func testOverwritingEventKeepsLocalOwner() throws {
        for localOwner in [me, other] {
            let eventId = makeEvent(owner: localOwner).id
            try context.save()
            var file = try BackupExporter.snapshot(scope: .event(eventId), context: context, deviceName: "x",
                                                   appVersion: "1", now: t0)
            let forger = UUID()
            file.events[0].owner = Ownership(deviceId: forger, deviceName: "幫手", since: t0)
            file.events[0].title = "改過"
            file.manifest.deviceId = forger

            try BackupImporter.overwriteEvent(with: file, eventId: eventId, incomingQRCodeIds: [], context: context,
                                              now: t0, defaults: defaults)
            let stored = try storedEvent(eventId)
            XCTAssertEqual(stored.title, "改過")
            XCTAssertEqual(stored.ownerDeviceId, localOwner)
        }
    }

    /// 場次檔合併來的（幫手）：只能收銀，標「來自 X」
    func testMergedEventFromOtherDeviceIsReadOnly() throws {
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
                              eventDuplicator: EventDuplicator(container: container),
                              transactionDataManager: TransactionRepository(container: container),
                              productRepository: ProductRepository(container: container),
                              qrCodeRepository: QRCodeRepository(container: container))
        vm.load()
        let model = try XCTUnwrap(vm.events.first)
        XCTAssertFalse(model.isOwnedByThisDevice)
        XCTAssertEqual(model.ownerLabel, String.localized("ownershipFrom \("老闆")"))
    }

    // MARK: - 刪除別台的場次時還沒傳回的交易

    func testUnsentTransactionCountSinceLastShare() throws {
        let event = makeEvent(owner: other)
        let product = makeProduct(in: event)
        func sale(at seconds: TimeInterval) {
            let item = SummaryItemModel.mock(productId: product.id, name: "抹茶大福", price: 70,
                                             categoryId: product.categoryId, quantity: 1,
                                             timestamp: t0.addingTimeInterval(seconds))
            let tx = CDTransactionEntity.make(from: TransactionModel.mock(eventId: event.id, eventTitle: "南港", items: [item],
                                                  totalAmount: 70, timestamp: t0.addingTimeInterval(seconds)), in: context)
            tx.eventId = event.id
        }
        sale(at: 10)
        sale(at: 30)
        try context.save()
        SharedEventRegistry.markShared(event.id, at: t0.addingTimeInterval(20), defaults: defaults)

        let vm = EventsViewModel(defaults: defaults)
        vm.updateDataManagers(eventRepository: EventRepository(container: container),
                              eventDuplicator: EventDuplicator(container: container),
                              transactionDataManager: TransactionRepository(container: container),
                              productRepository: ProductRepository(container: container),
                              qrCodeRepository: QRCodeRepository(container: container))
        vm.load()
        let model = try XCTUnwrap(vm.events.first)
        XCTAssertEqual(vm.unsentTransactionCount(for: model), 1)
        XCTAssertTrue(vm.deleteMessage(for: model).contains(String.localized("ownershipUnsentTransactions \(1) \("老闆")")))
    }
}
