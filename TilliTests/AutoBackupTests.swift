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

    private func makeQR(_ context: NSManagedObjectContext, updatedAt: Date) {
        let qr = CDQRCodeEntity(context: context)
        qr.id = UUID()
        qr.name = "QR"
        qr.imageData = Data([1])
        qr.sortOrder = 0
        qr.createdAt = now
        qr.updatedAt = updatedAt
    }

    /// async 測試不在主執行緒：在 viewContext 自己的佇列建 fixture 並存檔
    private func seedQR(_ container: NSPersistentContainer, updatedAt: Date) throws {
        let context = container.viewContext
        try context.performAndWait {
            makeQR(context, updatedAt: updatedAt)
            try context.save()
        }
    }

    func testDisabledByDefaultAndNeverBacksUpWhenOff_80b() {
        XCTAssertFalse(AutoBackupSetting.isEnabled(defaults: defaults))
        XCTAssertFalse(AutoBackupPolicy.shouldBackup(
            isEnabled: false, lastBackupAt: nil, latestChangeAt: now, now: now))
    }

    func testTurningOffKeepsExistingBackups_80b() async throws {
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

    func testBacksUpWhenNewerChangeAndIntervalElapsed_80() {
        let last = now
        XCTAssertTrue(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: last,
            latestChangeAt: last.addingTimeInterval(10), now: last.addingTimeInterval(3600)))
        XCTAssertTrue(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: nil, latestChangeAt: now, now: now))
    }

    func testSkipsWhenNoNewChanges_80() {
        XCTAssertFalse(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: now,
            latestChangeAt: now.addingTimeInterval(-5), now: now.addingTimeInterval(7200)))
        XCTAssertFalse(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: nil, latestChangeAt: nil, now: now))
    }

    func testSkipsWithinOneHour_81() {
        let change = now.addingTimeInterval(1)
        XCTAssertFalse(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: now, latestChangeAt: change,
            now: now.addingTimeInterval(59 * 60)))
        XCTAssertTrue(AutoBackupPolicy.shouldBackup(
            isEnabled: true, lastBackupAt: now, latestChangeAt: change,
            now: now.addingTimeInterval(60 * 60)))
    }

    func testUnavailableStoreDoesNotThrow_83() async {
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now, container: TestStore.makeInMemoryContainer(),
            store: BackupStore(directory: nil), defaults: defaults)
        XCTAssertFalse(ran)
        XCTAssertNil(defaults.object(forKey: AutoBackupScheduler.lastBackupKey))
    }

    func testRunWritesBackupAndRecordsTime() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container, updatedAt: now.addingTimeInterval(-100))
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

    func testLatestChangeTakesNewerOfDataAndRecordedChange() {
        XCTAssertNil(AutoBackupPolicy.latestChange(dataUpdatedAt: nil, localDataChangeAt: nil))
        XCTAssertEqual(AutoBackupPolicy.latestChange(dataUpdatedAt: now, localDataChangeAt: nil), now)
        XCTAssertEqual(AutoBackupPolicy.latestChange(dataUpdatedAt: nil, localDataChangeAt: now), now)
        XCTAssertEqual(AutoBackupPolicy.latestChange(dataUpdatedAt: now, localDataChangeAt: now.addingTimeInterval(5)),
                       now.addingTimeInterval(5))
        XCTAssertEqual(AutoBackupPolicy.latestChange(dataUpdatedAt: now.addingTimeInterval(5), localDataChangeAt: now),
                       now.addingTimeInterval(5))
    }

    /// 18:00 自動備份後，20:00 合併幫手的交易（帶舊時間）→ 下次進背景要再備份
    func testImportAfterLastBackupTriggersNextAutoBackup() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container, updatedAt: now.addingTimeInterval(-100))
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        defaults.set(now, forKey: AutoBackupScheduler.lastBackupKey)
        let store = BackupStore(directory: dir)

        let before = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: container, store: store, defaults: defaults)
        XCTAssertFalse(before, "資料的 updatedAt 都比上次備份舊")

        AutoBackupScheduler.recordLocalDataChange(at: now.addingTimeInterval(7000), defaults: defaults)
        let after = await AutoBackupScheduler.runIfNeeded(
            now: now.addingTimeInterval(7200), container: container, store: store, defaults: defaults)
        XCTAssertTrue(after)
        XCTAssertEqual(store.files(kind: .auto).count, 1)
    }

    /// R17：自動備份的檔名帶這台的裝置名稱，只刪這台超過 7 份的舊檔
    func testRunPrunesOnlyThisDevicesBackups() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container, updatedAt: now.addingTimeInterval(-100))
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

    /// 82d：寫完發 autoBackupDidFinish，開著的備份頁才會更新
    func testRunPostsFinishNotification_82d() async throws {
        let container = TestStore.makeInMemoryContainer()
        try seedQR(container, updatedAt: now.addingTimeInterval(-100))
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let posted = expectation(forNotification: .autoBackupDidFinish, object: nil)
        let ran = await AutoBackupScheduler.runIfNeeded(
            now: now, container: container, store: BackupStore(directory: dir), defaults: defaults)
        XCTAssertTrue(ran)
        await fulfillment(of: [posted], timeout: 2)
    }

    func testLatestChangeIsMaxUpdatedAtAcrossEntities() throws {
        let container = TestStore.makeInMemoryContainer()
        let context = container.viewContext
        XCTAssertNil(AutoBackupScheduler.latestChangeAt(context: context))
        makeQR(context, updatedAt: now)
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "E"
        event.startDate = now
        event.endDate = now
        event.dateType = EventDateType.multi.rawValue
        event.createdAt = now
        event.currency = "TWD"
        event.updatedAt = now.addingTimeInterval(500)
        try context.save()
        XCTAssertEqual(AutoBackupScheduler.latestChangeAt(context: context),
                       now.addingTimeInterval(500))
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
