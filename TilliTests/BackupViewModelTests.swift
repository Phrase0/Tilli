//
//  BackupViewModelTests.swift
//  TilliTests
//
//  「我的 → 備份與還原」：匯出整個 App（檔名、分享完成才提示成功）、讀取「檔案」選的 .tilli、
//  狀態文字與檔名（自動備份寫完的通知會更新）；
//  以及從其他 App 點開 .tilli 的處理（OpenedFileViewModel）。
//

import XCTest
import CoreData
@testable import Tilli

@MainActor
final class BackupViewModelTests: XCTestCase {

    private var container: NSPersistentContainer!
    private let suiteName = "BackupViewModelTests"
    private var defaults: UserDefaults!
    private var dir: URL!
    private var files: [URL] = []

    override func setUp() {
        super.setUp()
        container = TestStore.makeInMemoryContainer()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("BackupViewModelTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        for url in files { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        files = []
        try? FileManager.default.removeItem(at: dir)
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = nil
        container = nil
        super.tearDown()
    }

    private func makeViewModel(iCloud: BackupStore = BackupStore(directory: nil)) -> BackupViewModel {
        BackupViewModel(context: container.viewContext,
                        resolveICloud: { iCloud }, defaults: defaults,
                        now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    /// 111：換新手機：分享完成才把這台的場次交給換機代碼；取消不變
    func testTransferHandsOverOnlyAfterCompletedShare_111() async throws {
        let context = container.viewContext
        let event = CDEventEntity(context: context)
        event.id = UUID()
        event.title = "南港"
        event.startDate = Date(timeIntervalSince1970: 1_800_000_000)
        event.dateType = EventDateType.single.rawValue
        event.createdAt = event.startDate
        event.currency = "TWD"
        try context.save()
        let vm = makeViewModel()

        await vm.exportTransfer()
        let cancelled = try XCTUnwrap(vm.shareItem?.url)
        files.append(cancelled)
        XCTAssertTrue(cancelled.lastPathComponent.contains("-transfer-"))
        let code = try XCTUnwrap(try BackupCodec.decode(try Data(contentsOf: cancelled)).manifest.transferCode)
        vm.shareFinished(completed: false)
        XCTAssertTrue(event.ownership.isOwnedByThisDevice, "取消分享：這台還是擁有者")
        XCTAssertFalse(vm.showTransferSuccess)

        await vm.exportTransfer()
        let sent = try XCTUnwrap(vm.shareItem?.url)
        files.append(sent)
        let sentCode = try XCTUnwrap(try BackupCodec.decode(try Data(contentsOf: sent)).manifest.transferCode)
        XCTAssertNotEqual(code, sentCode, "每次產生新的換機代碼")
        vm.shareFinished(completed: true)
        XCTAssertEqual(event.ownerDeviceId, sentCode)
        XCTAssertTrue(vm.showTransferSuccess)
        XCTAssertFalse(vm.showExportSuccess)
        OwnershipLocalState.reset(defaults: defaults)
    }

    func testExportAllProducesFullBackupShareFile() async throws {
        let vm = makeViewModel()
        await vm.exportAll()
        let url = try XCTUnwrap(vm.shareItem?.url)
        files.append(url)
        XCTAssertFalse(vm.isExporting)
        let deviceName = DeviceName.current(defaults: defaults)
        XCTAssertEqual(url.lastPathComponent,
                       "Tilli-\(BackupStore.sanitizedDeviceName(deviceName))-all-"
                       + DateFormatter.fileTimestamp.string(from: Date(timeIntervalSince1970: 1_800_000_000)) + ".tilli")
        XCTAssertEqual(try BackupCodec.decode(try Data(contentsOf: url)).manifest.scope, .full)
    }

    private var sampleSnapshot: BackupSnapshot {
        BackupSnapshot(manifest: BackupManifest(createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                deviceName: "攤位 iPad"))
    }

    /// 82e：分享面板回報完成就顯示「匯出成功」（不等面板關閉的通知）；取消不顯示
    func testExportSuccessShownOnlyAfterCompletedShare_82e() async throws {
        let vm = makeViewModel()
        await vm.exportAll()
        files.append(try XCTUnwrap(vm.shareItem?.url))
        vm.shareFinished(completed: false)
        XCTAssertNil(vm.shareItem)
        XCTAssertFalse(vm.showExportSuccess)

        await vm.exportAll()
        files.append(try XCTUnwrap(vm.shareItem?.url))
        vm.shareFinished(completed: true)
        XCTAssertNil(vm.shareItem)
        XCTAssertTrue(vm.showExportSuccess)
    }

    func testPickedFileIsDecodedForImportFlow() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("picked.tilli")
        try BackupCodec.encode(sampleSnapshot).write(to: url)
        let vm = makeViewModel()
        await vm.importPickedFile(.success(url))
        XCTAssertEqual(vm.importRequest?.decoded, .success(sampleSnapshot))
        XCTAssertEqual(vm.importRequest?.sourceFileName, "picked.tilli")
        XCTAssertFalse(vm.isReadingPickedFile)
    }

    func testPickedFileFailureShowsUnreadable() async {
        let vm = makeViewModel()
        await vm.importPickedFile(.failure(CocoaError(.fileReadNoSuchFile)))
        XCTAssertNil(vm.importRequest)
        XCTAssertEqual(vm.errorMessage, String.localized("importErrorUnreadable"))

        await vm.importPickedFile(.success(dir.appendingPathComponent("missing.tilli")))
        XCTAssertNil(vm.importRequest)
    }

    func testStatusTextFollowsToggleAndICloud() async {
        let vm = makeViewModel()
        await vm.load()
        XCTAssertEqual(vm.statusText, String.localized("backupStatusOff"))
        vm.setAutoBackupEnabled(true)
        XCTAssertEqual(vm.statusText, String.localized("backupStatusICloudOff"))
        XCTAssertNil(vm.lastBackupFileName)
    }

    /// 82d：自動備份在背景寫完後，開著的頁面不用重進就顯示新的時間與檔名
    func testAutoBackupFinishRefreshesStatus_82d() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        AutoBackupSetting.setEnabled(true, defaults: defaults)
        let vm = makeViewModel(iCloud: BackupStore(directory: dir))
        await vm.load()
        XCTAssertEqual(vm.statusText, String.localized("backupStatusNever"))

        let at = Date(timeIntervalSince1970: 1_800_000_000)
        defaults.set(at, forKey: AutoBackupScheduler.lastBackupKey)
        defaults.set("Tilli-iPhone-auto-20270115_080000.tilli", forKey: AutoBackupScheduler.lastBackupFileNameKey)
        NotificationCenter.default.post(name: .autoBackupDidFinish, object: nil)

        let deadline = Date().addingTimeInterval(3)
        while vm.lastBackupFileName == nil, Date() < deadline {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(vm.statusText,
                       String.localized("backupStatusLast \(DateFormatter.dateTime.string(from: at))"))
        XCTAssertEqual(vm.lastBackupFileName, "Tilli-iPhone-auto-20270115_080000.tilli")
    }

    func testShowsLastPreRestoreFileName() {
        defaults.set("Tilli-iPhone-before-restore-20270115_080000.tilli",
                     forKey: AutoBackupScheduler.lastPreRestoreFileNameKey)
        XCTAssertEqual(makeViewModel().lastPreRestoreFileName, "Tilli-iPhone-before-restore-20270115_080000.tilli")
    }

    // MARK: - OpenedFileViewModel

    func testOpenedFileDecodesFileURL() async throws {
        let data = try BackupCodec.encode(sampleSnapshot)
        let vm = OpenedFileViewModel(read: { _ in data })
        await vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertEqual(vm.importRequest?.decoded, .success(sampleSnapshot))
        XCTAssertEqual(vm.importRequest?.sourceFileName, "a.tilli")
        XCTAssertFalse(vm.showUnreadableAlert)
        XCTAssertFalse(vm.isOpening)
    }

    /// 讀檔與解碼都不在主執行緒（大檔解碼很久，冷啟動卡住可能被系統關掉）
    func testOpenedFileReadsAndDecodesOffMainThread() async {
        let readOnMain = LockedFlag(), decodeOnMain = LockedFlag()
        let vm = OpenedFileViewModel(
            read: { _ in readOnMain.set(Thread.isMainThread); return Data([1]) },
            decode: { _ in decodeOnMain.set(Thread.isMainThread); return .failure(.unreadable) })
        await vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertEqual(readOnMain.value, false)
        XCTAssertEqual(decodeOnMain.value, false)
        // 讀得到但內容讀不懂：照樣打開匯入流程，由流程顯示「檔案無法讀取」
        XCTAssertEqual(vm.importRequest?.decoded, .failure(.unreadable))
    }

    func testOpenedFileUnreadableShowsAlertAndIgnoresNonFileURLs() async {
        let vm = OpenedFileViewModel(read: { _ in throw CocoaError(.fileReadNoSuchFile) })
        await vm.open(URL(string: "https://example.com/a.tilli")!)
        XCTAssertFalse(vm.showUnreadableAlert)
        await vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertTrue(vm.showUnreadableAlert)
        XCTAssertNil(vm.importRequest)
    }

    /// 原地開啟的使用者原檔不能被刪；只有這個 App Documents/Inbox/ 裡的副本讀完才刪
    func testReadExternalDeletesOnlyAppInboxCopies() throws {
        let other = dir.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        let userFile = other.appendingPathComponent("a.tilli")
        try Data([1]).write(to: userFile)
        XCTAssertEqual(try BackupFileIO.readExternal(userFile), Data([1]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: userFile.path), "別的資料夾剛好叫 Inbox 也不刪")

        let documents = try XCTUnwrap(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let copy = inbox.appendingPathComponent("readExternal-\(UUID().uuidString).tilli")
        try Data([2]).write(to: copy)
        XCTAssertEqual(try BackupFileIO.readExternal(copy), Data([2]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
    }
}

/// 背景 closure 回報結果用
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool?
    var value: Bool? { lock.lock(); defer { lock.unlock() }; return stored }
    func set(_ v: Bool) { lock.lock(); stored = v; lock.unlock() }
}
