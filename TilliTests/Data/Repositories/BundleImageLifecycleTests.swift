//
//  BundleImageLifecycleTests.swift
//  TilliTests
//
//  套餐照片（`CDBundleEntity.imageData`）的生命週期：存檔失敗不動原本的照片、換照片寫入、
//  單獨刪除立刻清掉、刪除場次保留。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class BundleImageLifecycleTests: XCTestCase {

    private var container: NSPersistentContainer!
    private var context: NSManagedObjectContext { container.viewContext }
    private let daifuku = ProductModel.mock(name: "大福", price: 40)
    private let matcha = ProductModel.mock(name: "抹茶", price: 60)

    override func setUp() async throws {
        try await super.setUp()
        container = TestStore.makeInMemoryContainer()
    }

    override func tearDown() async throws {
        container = nil
        try await super.tearDown()
    }

    private func solidImage(_ color: UIColor) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            color.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
    }

    private func makeEvent(owner: UUID? = nil) -> CDEventEntity {
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "場次"
        event.startDate = Date()
        event.createdAt = Date()
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        if let owner { event.ownership = Ownership(deviceId: owner, deviceName: "老闆", since: Date()) }
        return event
    }

    /// 存好一個有照片的套餐，回傳從資料庫讀回的 model（帶著 imageData）
    private func storedBundleWithPhoto(in event: CDEventEntity) throws -> BundleModel {
        var bundle = BundleModel.fixedMock(name: "下午茶套餐", price: 50, productIds: [daifuku.id, matcha.id])
        bundle.imageData = ImageProcessor.processForLocal(solidImage(.red), type: .thumbnail)
        bundle.imageUpdatedAt = Date(timeIntervalSince1970: 1_700_000_000)
        event.insertBundles([bundle])
        try context.save()
        return try XCTUnwrap(try event.storedBundles().first)
    }

    private func formViewModel(editing bundle: BundleModel, event: CDEventEntity) -> BundleFormViewModel {
        BundleFormViewModel(kind: .fixed, editing: bundle, event: event.toModel(), bundles: [bundle],
                            products: [daifuku, matcha])
    }

    // MARK: - 編輯存檔失敗 → 原本的照片不動

    func testEditSaveFailureKeepsPreviousPhoto() throws {
        // 不是擁有者：內容（照片）變更被拒絕
        let event = makeEvent(owner: UUID())
        let bundle = try storedBundleWithPhoto(in: event)
        let viewModel = formViewModel(editing: bundle, event: event)
        viewModel.image = solidImage(.blue)

        XCTAssertFalse(viewModel.save(using: BundleRepository(container: container)))
        XCTAssertTrue(viewModel.showSaveFailedAlert)
        XCTAssertEqual(try event.storedBundles().first?.imageData, bundle.imageData, "原本的照片不動")
    }

    func testRemovingPhotoThenSaveFailureKeepsPhoto() throws {
        let event = makeEvent(owner: UUID())
        let bundle = try storedBundleWithPhoto(in: event)
        let viewModel = formViewModel(editing: bundle, event: event)
        viewModel.image = nil

        XCTAssertFalse(viewModel.save(using: BundleRepository(container: container)))
        XCTAssertNotNil(try event.storedBundles().first?.imageData, "移除照片後存檔失敗，照片還在")
    }

    // MARK: - 換照片 → imageData、imageUpdatedAt

    func testEditingLoadsStoredPhoto() throws {
        let event = makeEvent()
        let bundle = try storedBundleWithPhoto(in: event)

        XCTAssertNotNil(formViewModel(editing: bundle, event: event).image)
    }

    func testChangingBundlePhotoStoresImageDataAndUpdatesImageUpdatedAt() throws {
        let event = makeEvent()
        let bundle = try storedBundleWithPhoto(in: event)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let viewModel = formViewModel(editing: bundle, event: event)
        viewModel.image = solidImage(.blue)

        XCTAssertTrue(viewModel.save(using: BundleRepository(container: container), now: now))
        let saved = try XCTUnwrap(try event.storedBundles().first)
        XCTAssertEqual(saved.imageUpdatedAt, now)
        XCTAssertNotNil(saved.imageData.flatMap(UIImage.init(data:)))
        XCTAssertNotEqual(saved.imageData, bundle.imageData)
    }

    func testRemovingPhotoClearsImageData() throws {
        let event = makeEvent()
        let bundle = try storedBundleWithPhoto(in: event)
        let viewModel = formViewModel(editing: bundle, event: event)
        viewModel.image = nil

        XCTAssertTrue(viewModel.save(using: BundleRepository(container: container)))
        XCTAssertNil(try event.storedBundles().first?.imageData)
    }

    func testSavingWithoutPhotoChangeKeepsPhotoAndImageUpdatedAt() throws {
        let event = makeEvent()
        let bundle = try storedBundleWithPhoto(in: event)
        let viewModel = formViewModel(editing: bundle, event: event)
        viewModel.name = "改名套餐"

        XCTAssertTrue(viewModel.save(using: BundleRepository(container: container),
                                     now: Date(timeIntervalSince1970: 1_800_000_000)))
        let saved = try XCTUnwrap(try event.storedBundles().first)
        XCTAssertEqual(saved.name, "改名套餐")
        XCTAssertEqual(saved.imageData, bundle.imageData, "沒換照片 → 照片不能被清掉")
        XCTAssertEqual(saved.imageUpdatedAt, bundle.imageUpdatedAt)
    }

    // MARK: - 單獨刪除套餐 → 照片立刻清掉

    func testDeletingBundleClearsPhotoImmediately() throws {
        let event = makeEvent()
        let bundle = try storedBundleWithPhoto(in: event)

        let dataSource = EventDataSource(event: event.toModel())
        dataSource.attach(eventRepository: EventRepository(container: container),
                          productRepository: ProductRepository(container: container),
                          transactionRepository: TransactionRepository(container: container),
                          inventoryChangeRepository: InventoryChangeRepository(container: container),
                          bundleRepository: BundleRepository(container: container))
        let viewModel = InventoryBundleDetailViewModel(dataSource: dataSource, bundleId: bundle.id)
        viewModel.updateRepositories(bundleRepository: BundleRepository(container: container))
        viewModel.handleDeleteAction()
        XCTAssertTrue(viewModel.confirmAlert(try XCTUnwrap(viewModel.alert)))

        XCTAssertTrue(try event.storedBundles().isEmpty, "軟刪除")
        let deleted = try XCTUnwrap(try event.storedBundles(includeDeleted: true).first)
        XCTAssertNotNil(deleted.deletedAt)
        XCTAssertNil(deleted.imageData, "照片立刻清掉")
        XCTAssertNil(viewModel.bundle, "詳細頁重新載入，返回清單")
    }

    // MARK: - 刪除場次 → 套餐照片保留（30 天後由啟動清理處理）

    func testDeletingEventKeepsItsBundlePhotos() throws {
        let event = makeEvent()
        let other = makeEvent()
        _ = try storedBundleWithPhoto(in: event)
        _ = try storedBundleWithPhoto(in: other)

        XCTAssertTrue(EventRepository(container: container).deleteEvent(event.id))

        let deleted = try XCTUnwrap(try event.storedBundles(includeDeleted: true).first)
        XCTAssertNotNil(deleted.imageData, "跟著場次刪除的套餐照片保留 30 天")
        XCTAssertNotNil(try other.storedBundles().first?.imageData, "別的場次的照片不能被動")
    }
}
