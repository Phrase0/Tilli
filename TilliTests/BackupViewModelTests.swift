//
//  BackupViewModelTests.swift
//  TilliTests
//
//  「我的 → 備份與還原」：匯出整個 App、讀取備份與外部檔案、狀態文字；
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

    private func makeViewModel() -> BackupViewModel {
        let unavailable = BackupStore(directory: nil)
        return BackupViewModel(context: container.viewContext, localStore: BackupStore(directory: dir),
                               resolveICloud: { unavailable }, defaults: defaults,
                               now: { Date(timeIntervalSince1970: 1_800_000_000) })
    }

    func testExportAllProducesFullBackupShareFile() async throws {
        let vm = makeViewModel()
        await vm.exportAll()
        let url = try XCTUnwrap(vm.shareItem?.url)
        files.append(url)
        XCTAssertFalse(vm.isExporting)
        XCTAssertTrue(url.lastPathComponent.hasPrefix("Tilli-\(String.localized("backupFileNameAll"))-"))
        XCTAssertEqual(try BackupCodec.decode(try Data(contentsOf: url)).manifest.scope, .full)
    }

    private var sampleSnapshot: BackupSnapshot {
        BackupSnapshot(manifest: BackupManifest(createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                                                deviceName: "攤位 iPad"))
    }

    func testOpenLocalBackupHandsDecodedSnapshotToImportFlow() async throws {
        let store = BackupStore(directory: dir)
        try store.write(try BackupCodec.encode(sampleSnapshot), createdAt: Date(timeIntervalSince1970: 1_800_000_000),
                        deviceName: "攤位 iPad")
        let vm = makeViewModel()
        await vm.load()
        let entry = try XCTUnwrap(vm.entries.first)
        XCTAssertEqual(entry.source, .local)
        XCTAssertEqual(entry.file.deviceName, "攤位 iPad")
        XCTAssertEqual(vm.subtitle(for: entry), String.localized("backupSourceLocal") + "・攤位 iPad")

        await vm.open(entry)
        XCTAssertEqual(vm.importRequest?.decoded, .success(sampleSnapshot))
        XCTAssertNil(vm.loadingEntryId)
    }

    func testOpenUnreadableBackupStillOpensImportFlowWithError() async throws {
        let store = BackupStore(directory: dir)
        try store.write(Data("x".utf8), createdAt: Date(timeIntervalSince1970: 1_800_000_000), deviceName: "iPhone")
        let vm = makeViewModel()
        await vm.load()
        await vm.open(try XCTUnwrap(vm.entries.first))
        XCTAssertEqual(vm.importRequest?.decoded, .failure(.unreadable))
    }

    func testPickedFileIsDecodedForImportFlow() async throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("picked.tilli")
        try BackupCodec.encode(sampleSnapshot).write(to: url)
        let vm = makeViewModel()
        await vm.importPickedFile(.success(url))
        XCTAssertEqual(vm.importRequest?.decoded, .success(sampleSnapshot))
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
    }

    // MARK: - OpenedFileViewModel

    func testOpenedFileDecodesFileURL() async throws {
        let data = try BackupCodec.encode(sampleSnapshot)
        let vm = OpenedFileViewModel(read: { _ in data })
        await vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertEqual(vm.importRequest?.decoded, .success(sampleSnapshot))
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
}

/// 背景 closure 回報結果用
private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool?
    var value: Bool? { lock.lock(); defer { lock.unlock() }; return stored }
    func set(_ v: Bool) { lock.lock(); stored = v; lock.unlock() }
}
