//
//  BackupStoreTests.swift
//  TilliTests
//
//  備份檔存放：檔名（含裝置名稱，舊檔名照樣讀）、列出（含 iCloud 未下載佔位檔）、保留份數（可只算這台）、讀取。
//

import XCTest
@testable import Tilli

final class BackupStoreTests: XCTestCase {

    private var dir: URL!

    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("BackupStoreTests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        super.tearDown()
    }

    private func date(_ offset: TimeInterval) -> Date {
        Date(timeIntervalSince1970: 1_800_000_000 + offset)
    }

    func testPruneKeepsNewestSeven_82() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<8 { _ = try store.write(Data([UInt8(i)]), createdAt: date(Double(i) * 10), deviceName: "iPhone") }
        store.prune(keep: AutoBackupPolicy.keepCount)
        let files = store.list()
        XCTAssertEqual(files.count, 7)
        XCTAssertFalse(files.contains { $0.createdAt == date(0) })
        XCTAssertEqual(files.first?.createdAt, date(70))
    }

    func testUnavailableStoreDoesNotThrow_83() {
        let store = BackupStore(directory: nil)
        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(store.list(), [])
        XCTAssertThrowsError(try store.write(Data(), createdAt: date(0), deviceName: "iPhone"))
        store.prune(keep: 7)
    }

    func testWriteUsesStableFileNameWithDeviceName() throws {
        let store = BackupStore(directory: dir)
        let url = try store.write(Data([1]), createdAt: Date(timeIntervalSince1970: 0), deviceName: "小美的 iPhone")
        XCTAssertEqual(url.lastPathComponent, "Tilli-小美的 iPhone-19700101-000000.tilli")
        XCTAssertEqual(store.list().first?.deviceName, "小美的 iPhone")
    }

    func testDeviceNameIsSanitizedForFileName() {
        let zero = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(BackupStore.fileName(for: zero, deviceName: "A/B:C"), "Tilli-A-B-C-19700101-000000.tilli")
        XCTAssertEqual(BackupStore.fileName(for: zero, deviceName: ".隱藏"), "Tilli-隱藏-19700101-000000.tilli")
        XCTAssertEqual(BackupStore.fileName(for: zero, deviceName: "  "), "Tilli-device-19700101-000000.tilli")
        XCTAssertEqual(BackupStore.sanitizedDeviceName("A/B:C"), "A-B-C")
    }

    func testParsesNewAndOldFileNames() {
        let new = BackupStore.parse(fileName: "Tilli-My-iPad-20280101-000000.tilli")
        XCTAssertEqual(new?.deviceName, "My-iPad", "裝置名稱可以含「-」")
        XCTAssertEqual(new?.createdAt, BackupStore.parse(fileName: "Tilli-20280101-000000.tilli")?.createdAt)
        let old = BackupStore.parse(fileName: "Tilli-20280101-000000.tilli")
        XCTAssertNotNil(old)
        XCTAssertNil(old?.deviceName, "舊檔名沒有裝置名稱")
        XCTAssertNil(BackupStore.parse(fileName: "Tilli-全部-20280101.tilli"), "分享用檔名不是自動備份")
        XCTAssertNil(BackupStore.parse(fileName: "Tilli--20280101-000000.tilli"))
        XCTAssertNil(BackupStore.parse(fileName: "notes.txt"))
    }

    func testListIncludesNotDownloadedPlaceholder() throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([1]), createdAt: date(0), deviceName: "iPhone")
        let placeholder = dir.appendingPathComponent(".Tilli-iPad-20280101-000000.tilli.icloud")
        try Data().write(to: placeholder)
        let files = store.list()
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files.first?.isDownloaded, false)
        XCTAssertEqual(files.first?.deviceName, "iPad")
        XCTAssertEqual(files.first?.createdAt,
                       BackupStore.parse(fileName: "Tilli-iPad-20280101-000000.tilli")?.createdAt)
        XCTAssertEqual(files.last?.isDownloaded, true)
    }

    func testListKeepsOldStyleFileNames() throws {
        let store = BackupStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data([1]).write(to: dir.appendingPathComponent("Tilli-20280101-000000.tilli"))
        let file = try XCTUnwrap(store.list().first)
        XCTAssertNil(file.deviceName)
        XCTAssertTrue(file.isDownloaded)
    }

    /// R17：同一個 Apple ID 的兩台共用 iCloud 資料夾；自動備份只刪這台的舊檔，每台各留 7 份
    func testPruneForDeviceKeepsSevenPerDeviceAndLeavesOthers() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<9 { _ = try store.write(Data([1]), createdAt: date(Double(i) * 10), deviceName: "iPhone") }
        for i in 0..<3 { _ = try store.write(Data([2]), createdAt: date(Double(i) * 10 - 5), deviceName: "iPad") }
        try Data([3]).write(to: dir.appendingPathComponent("Tilli-20000101-000000.tilli"))

        store.prune(keep: 7, deviceName: "iPhone")

        let files = store.list()
        XCTAssertEqual(files.filter { $0.deviceName == "iPhone" }.count, 7)
        XCTAssertFalse(files.contains { $0.deviceName == "iPhone" && $0.createdAt == date(10) })
        XCTAssertEqual(files.filter { $0.deviceName == "iPad" }.count, 3, "別台的備份不動")
        XCTAssertEqual(files.filter { $0.deviceName == nil }.count, 1, "舊檔名（不知道是哪台）不動")
    }

    func testPruneForDeviceMatchesSanitizedName() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<3 { _ = try store.write(Data([1]), createdAt: date(Double(i)), deviceName: "A/B") }
        store.prune(keep: 1, deviceName: "A/B")
        XCTAssertEqual(store.list().count, 1)
    }

    func testListIgnoresUnrelatedFiles() throws {
        let store = BackupStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("notes.txt"))
        XCTAssertEqual(store.list(), [])
    }

    func testReadReturnsWrittenData() async throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([9, 8, 7]), createdAt: date(0), deviceName: "iPhone")
        let data = try await store.read(store.list()[0])
        XCTAssertEqual(data, Data([9, 8, 7]))
    }

    func testReadPlaceholderWaitsForDownload() async throws {
        let store = BackupStore(directory: dir, downloadTimeout: 5, pollInterval: 0.05)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "Tilli-小美的 iPhone-20270101-000000.tilli"
        try Data().write(to: dir.appendingPathComponent(".\(name).icloud"))
        let target = dir.appendingPathComponent(name)
        let payload = Data([4, 2])
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            try? payload.write(to: target)
        }
        let file = try XCTUnwrap(store.list().first)
        XCTAssertFalse(file.isDownloaded)
        let data = try await store.read(file)
        XCTAssertEqual(data, payload)
    }

    func testReadPlaceholderTimesOut() async throws {
        let store = BackupStore(directory: dir, downloadTimeout: 0.2, pollInterval: 0.05)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent(".Tilli-20270101-000000.tilli.icloud"))
        let file = try XCTUnwrap(store.list().first)
        do {
            _ = try await store.read(file)
            XCTFail("應該逾時")
        } catch BackupStoreError.downloadTimedOut {
        }
    }
}
