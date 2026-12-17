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
        AccountIdentity.override = [UUID()]  // 有開 iCloud 雲碟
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
        BackupViewModel(exporter: BackupExporter(context: container.viewContext),
                        resolveICloud: { iCloud }, defaults: defaults,
                        now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    /// 匯出前沒設定收銀裝置名稱：先跳出填寫，不產生檔案
    func testExportRequiresDeviceName() async throws {
        let vm = makeViewModel()
        await vm.requestExportAll()
        XCTAssertTrue(vm.showDeviceNamePrompt)
        XCTAssertNil(vm.shareItem)

        DeviceName.set("攤位 iPad", defaults: defaults)
        vm.showDeviceNamePrompt = false
        await vm.requestExportAll()
        XCTAssertFalse(vm.showDeviceNamePrompt)
        files.append(try XCTUnwrap(vm.shareItem?.url))
    }

    /// 沒開 iCloud 雲碟：不能匯出整個 App（整個 App 的備份只能還原到同一個 Apple ID）；有開時檔案帶帳號代碼
    func testExportAllNeedsICloudAndCarriesAccountCode() async throws {
        let account = UUID()
        AccountIdentity.override = []
        let vm = makeViewModel()
        await vm.exportAll()
        XCTAssertNil(vm.shareItem)
        XCTAssertEqual(vm.errorMessage, String.localized("backupExportNeedsICloud"))

        AccountIdentity.override = [account]
        await vm.exportAll()
        let url = try XCTUnwrap(vm.shareItem?.url)
        files.append(url)
        XCTAssertEqual(try BackupCodec.decode(try Data(contentsOf: url)).manifest.accountCode, account)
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

    /// 分享面板回報完成就顯示「匯出成功」（不等面板關閉的通知）；取消不顯示
    func testExportSuccessShownOnlyAfterCompletedShare() async throws {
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

    /// 自動備份在背景寫完後，開著的頁面不用重進就顯示新的時間與檔名
    func testAutoBackupFinishRefreshesStatus() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        AutoBackupSettings(defaults: defaults).isEnabled = true
        let vm = makeViewModel(iCloud: BackupStore(directory: dir))
        await vm.load()
        XCTAssertEqual(vm.statusText, String.localized("backupStatusNever"))

        let at = Date(timeIntervalSince1970: 1_800_000_000)
        AutoBackupSettings(defaults: defaults)
            .recordAutoBackup(at: at, fileName: "Tilli-iPhone-auto-20270115_080000.tilli", contentHash: "h")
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
        AutoBackupSettings(defaults: defaults)
            .recordPreRestoreBackup(fileName: "Tilli-iPhone-before-restore-20270115_080000.tilli")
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

        try skipOnDevice("iOS 不允許 App 自己建立 Documents/Inbox")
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
