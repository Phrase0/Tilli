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

    func testOpenLocalBackupHandsDataToImportFlow() async throws {
        let store = BackupStore(directory: dir)
        try store.write(Data("x".utf8), createdAt: Date(timeIntervalSince1970: 1_800_000_000))
        let vm = makeViewModel()
        await vm.load()
        let entry = try XCTUnwrap(vm.entries.first)
        XCTAssertEqual(entry.source, .local)

        await vm.open(entry)
        XCTAssertEqual(vm.importRequest?.data, Data("x".utf8))
        XCTAssertNil(vm.loadingEntryId)
    }

    func testPickedFileFailureShowsUnreadable() {
        let vm = makeViewModel()
        vm.importPickedFile(.failure(CocoaError(.fileReadNoSuchFile)))
        XCTAssertNil(vm.importRequest)
        XCTAssertEqual(vm.errorMessage, String.localized("importErrorUnreadable"))

        vm.importPickedFile(.success(dir.appendingPathComponent("missing.tilli")))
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

    func testOpenedFileReadsFileURL() {
        let vm = OpenedFileViewModel(read: { _ in Data([1, 2]) })
        vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertEqual(vm.importRequest?.data, Data([1, 2]))
        XCTAssertFalse(vm.showUnreadableAlert)
    }

    func testOpenedFileUnreadableShowsAlertAndIgnoresNonFileURLs() {
        let vm = OpenedFileViewModel(read: { _ in throw CocoaError(.fileReadNoSuchFile) })
        vm.open(URL(string: "https://example.com/a.tilli")!)
        XCTAssertFalse(vm.showUnreadableAlert)
        vm.open(URL(fileURLWithPath: "/tmp/a.tilli"))
        XCTAssertTrue(vm.showUnreadableAlert)
        XCTAssertNil(vm.importRequest)
    }
}
