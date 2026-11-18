//
//  BackupStoreTests.swift
//  TilliTests
//
//  備份檔存放：檔名、列出（含 iCloud 未下載佔位檔）、保留份數、讀取。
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
        for i in 0..<8 { _ = try store.write(Data([UInt8(i)]), createdAt: date(Double(i) * 10)) }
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
        XCTAssertThrowsError(try store.write(Data(), createdAt: date(0)))
        store.prune(keep: 7)
    }

    func testWriteUsesStableFileName() throws {
        let store = BackupStore(directory: dir)
        let url = try store.write(Data([1]), createdAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(url.lastPathComponent, "Tilli-19700101-000000.tilli")
    }

    func testListIncludesNotDownloadedPlaceholder() throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([1]), createdAt: date(0))
        let placeholder = dir.appendingPathComponent(".Tilli-20280101-000000.tilli.icloud")
        try Data().write(to: placeholder)
        let files = store.list()
        XCTAssertEqual(files.count, 2)
        XCTAssertEqual(files.first?.isDownloaded, false)
        XCTAssertEqual(files.first?.createdAt,
                       BackupStore.createdAt(fromFileName: "Tilli-20280101-000000.tilli"))
        XCTAssertEqual(files.last?.isDownloaded, true)
    }

    func testListIgnoresUnrelatedFiles() throws {
        let store = BackupStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("notes.txt"))
        XCTAssertEqual(store.list(), [])
    }

    func testReadReturnsWrittenData() async throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([9, 8, 7]), createdAt: date(0))
        let data = try await store.read(store.list()[0])
        XCTAssertEqual(data, Data([9, 8, 7]))
    }

    func testReadPlaceholderWaitsForDownload() async throws {
        let store = BackupStore(directory: dir, downloadTimeout: 5, pollInterval: 0.05)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "Tilli-20270101-000000.tilli"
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
