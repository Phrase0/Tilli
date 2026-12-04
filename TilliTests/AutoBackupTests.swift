//
//  AutoBackupTests.swift
//  TilliTests
//
//  自動備份：開關、時機判斷、排程（含 iCloud 不可用）。
//

import XCTest
import CoreData
@testable import Tilli

final class AutoBackupTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var dir: URL!

    override func setUp() {
        super.setUp()
        suiteName = "AutoBackupTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutoBackupTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func makeQR(_ context: NSManagedObjectContext, name: String = "QR") {
        let qr = CDQRCodeEntity(context: context)
        qr.id = UUID()
        qr.name = name
        qr.imageData = Data([1])
        qr.sortOrder = 0
        qr.createdAt = now
    }

    /// async 測試不在主執行緒：在 viewContext 自己的佇列建 fixture 並存檔
    private func seedQR(_ container: NSPersistentContainer, name: String = "QR") throws {
        let context = container.viewContext
        try context.performAndWait {
            makeQR(context, name: name)
            try context.save()
        }
    }

    func testDisabledByDefaultAndNeverBacksUpWhenOff() {
        XCTAssertFalse(AutoBackupSetting.isEnabled(defaults: defaults))
        XCTAssertFalse(AutoBackupPolicy.isDue(isEnabled: false, lastBackupAt: nil, now: now))
    }

    func testTurningOffKeepsExistingBackups() async throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([1]), kind: .auto, createdAt: now, deviceName: "iPhone")
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        AutoBackupSetting.setEnabled(false, defaults: defaults)
        XCTAssertFalse(AutoBackupSetting.isEnabled(defaults: defaults))
        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: TestStore.makeInMemoryContainer(),
            store: store, defaults: defaults)
        XCTAssertFalse(ran)
        XCTAssertEqual(store.files(kind: .auto).count, 1)
    }

    func testDueWhenIntervalElapsedOrNeverBackedUp() {
        XCTAssertTrue(AutoBackupPolicy.isDue(isEnabled: true, lastBackupAt: nil, now: now))
        XCTAssertFalse(AutoBackupPolicy.isDue(isEnabled: true, lastBackupAt: now, now: now.addingTimeInterval(59 * 60)))
        XCTAssertTrue(AutoBackupPolicy.isDue(isEnabled: true, lastBackupAt: now, now: now.addingTimeInterval(60 * 60)))
    }

    func testChangedOnlyWhenHashDiffers() {
        XCTAssertTrue(AutoBackupPolicy.hasChanged(contentHash: "a", lastContentHash: nil))
        XCTAssertFalse(AutoBackupPolicy.hasChanged(contentHash: "a", lastContentHash: "a"))
        XCTAssertTrue(AutoBackupPolicy.hasChanged(contentHash: "b", lastContentHash: "a"))
    }

    func testContentHashIgnoresManifestButNotData() throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container)
        let context = container.viewContext
        func hash(at date: Date) throws -> String {
            try AutoBackupScheduler.contentHash(of: BackupExporter.snapshot(
                scope: .full, context: context, deviceName: "x", appVersion: "1", now: date))
        }
        let before = try hash(at: now)
        XCTAssertEqual(before, try hash(at: now.addingTimeInterval(999)), "只差匯出時間：相同")
        makeQR(context, name: "另一個")
        try context.save()
        XCTAssertNotEqual(before, try hash(at: now), "資料變了：不同")
    }

    /// 套餐或套餐照片改了，內容雜湊也要變（下次自動備份才會寫）
    func testContentHashChangesWhenBundleOrPhotoChanges() throws {
        let container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "南港"
        event.startDate = now
        event.createdAt = now
        event.currency = "TWD"
        event.dateType = EventDateType.single.rawValue
        let bundle = event.insertBundles([BundleModel.fixedMock(name: "套餐")])[0]
        try context.save()
        func hash() throws -> String {
            try AutoBackupScheduler.contentHash(of: BackupExporter.snapshot(
                scope: .full, context: context, deviceName: "x", appVersion: "1", now: now))
        }
        let original = try hash()

        bundle.name = "改名"
        try context.save()
        let renamed = try hash()
        XCTAssertNotEqual(original, renamed, "套餐改了")

        bundle.imageData = Data([1, 2])
        try context.save()
        let withPhoto = try hash()
        XCTAssertNotEqual(renamed, withPhoto, "加了照片")

        bundle.imageData = Data([3])
        try context.save()
        XCTAssertNotEqual(withPhoto, try hash(), "換了照片")
    }

    func testUnavailableStoreDoesNotThrow() async {
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now, container: TestStore.makeInMemoryContainer(),
            store: BackupStore(directory: nil), defaults: defaults)
        XCTAssertFalse(ran)
        XCTAssertNil(defaults.object(forKey: AutoBackupScheduler.lastBackupKey))
    }

    func testRunWritesBackupAndRecordsTime() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let store = BackupStore(directory: dir)

        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now, container: container, store: store, defaults: defaults)
        XCTAssertTrue(ran)
        XCTAssertEqual(store.files(kind: .auto).count, 1)
        XCTAssertEqual(AutoBackupScheduler.lastBackupAt(defaults: defaults), now)
        XCTAssertEqual(defaults.string(forKey: AutoBackupScheduler.lastBackupFileNameKey),
                       store.files(kind: .auto).first?.fileName, "記下檔名給備份頁顯示")

        // 沒有新變更：不再備份
        let again = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: container, store: store, defaults: defaults)
        XCTAssertFalse(again)
        XCTAssertEqual(store.files(kind: .auto).count, 1)
    }

    /// 18:00 自動備份後，20:00 合併幫手的交易（帶舊時間）→ 內容變了，下次進背景要再備份
    func testImportAfterLastBackupTriggersNextAutoBackup() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let store = BackupStore(directory: dir)
        let first = await AutoBackupScheduler.runIfNeeded(now: now, container: container, store: store, defaults: defaults)
        XCTAssertTrue(first)

        let unchanged = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: container, store: store, defaults: defaults)
        XCTAssertFalse(unchanged, "內容沒變")

        try seedQR(container, name: "匯入的碼")
        let after = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: container, store: store, defaults: defaults)
        XCTAssertTrue(after)
        XCTAssertEqual(store.files(kind: .auto).count, 2)
    }

    /// 自動備份的檔名帶這台的裝置名稱，只刪這台超過 7 份的舊檔
    func testRunPrunesOnlyThisDevicesBackups() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        DeviceName.set("小美的 iPhone", defaults: defaults)
        let store = BackupStore(directory: dir)
        for i in 1...7 {
            _ = try store.write(Data([1]), kind: .auto, createdAt: now.addingTimeInterval(Double(-i) * 7200), deviceName: "小美的 iPhone")
            _ = try store.write(Data([2]), kind: .auto, createdAt: now.addingTimeInterval(Double(-i) * 7200 + 60), deviceName: "老闆的 iPad")
        }

        let ran = await AutoBackupScheduler.runIfNeeded(now: now, container: container, store: store, defaults: defaults)

        XCTAssertTrue(ran)
        let files = store.files(kind: .auto)
        XCTAssertEqual(files.filter { $0.deviceName == "小美的 iPhone" }.count, 7)
        XCTAssertEqual(files.first { $0.deviceName == "小美的 iPhone" }?.fileName,
                       BackupStore.fileName(kind: .auto, date: now, deviceName: "小美的 iPhone"))
        XCTAssertEqual(files.filter { $0.deviceName == "老闆的 iPad" }.count, 7, "另一台的備份不動")
    }

    /// 寫完發 autoBackupDidFinish，開著的備份頁才會更新
    func testRunPostsFinishNotification() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let posted = expectation(forNotification: .autoBackupDidFinish, object: nil)
        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now, container: container, store: BackupStore(directory: dir), defaults: defaults)
        XCTAssertTrue(ran)
        await fulfillment(of: [posted], timeout: 2)
    }

    func testBackupStatusText() {
        XCTAssertEqual(BackupStatus.make(defaults: defaults, iCloudAvailable: true).isEnabled, false)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        defaults.set(now, forKey: AutoBackupScheduler.lastBackupKey)
        let s = BackupStatus.make(defaults: defaults, iCloudAvailable: false)
        XCTAssertTrue(s.isEnabled)
        XCTAssertEqual(s.lastBackupAt, now)
        XCTAssertFalse(s.iCloudAvailable)
    }
}
