//
//  BackupStoreTests.swift
//  TilliTests
//
//  備份檔存放：檔名（裝置名稱、種類、手機所在地時間，spec §7.5）、依種類列出（含 iCloud 未下載佔位檔）、
//  保留份數（依建立時間、可只算這台、可保護正在匯入的檔）。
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

    private func stamp(_ date: Date) -> String { DateFormatter.fileTimestamp.string(from: date) }

    func testPruneKeepsNewestSeven_82() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<8 {
            _ = try store.write(Data([UInt8(i)]), kind: .auto, createdAt: date(Double(i) * 10), deviceName: "iPhone")
        }
        store.prune(keep: AutoBackupPolicy.keepCount, kind: .auto)
        let names = store.files(kind: .auto).map(\.fileName)
        XCTAssertEqual(names.count, 7)
        XCTAssertFalse(names.contains(BackupStore.fileName(kind: .auto, date: date(0), deviceName: "iPhone")))
        XCTAssertEqual(names.first, BackupStore.fileName(kind: .auto, date: date(70), deviceName: "iPhone"))
    }

    /// 82：清理只算同一種類；手動匯出、別的種類都不動
    func testPruneOnlyTouchesItsKind_82() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<3 {
            _ = try store.write(Data([1]), kind: .auto, createdAt: date(Double(i)), deviceName: "iPhone")
            _ = try store.write(Data([2]), kind: .beforeRestore, createdAt: date(Double(i)), deviceName: "iPhone")
        }
        let export = dir.appendingPathComponent(BackupFileIO.shareFileName(title: "iPhone-all", date: date(0)))
        try Data([3]).write(to: export)

        store.prune(keep: 1, kind: .auto)

        XCTAssertEqual(store.files(kind: .auto).count, 1)
        XCTAssertEqual(store.files(kind: .beforeRestore).count, 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: export.path), "手動匯出的檔 App 不刪")
    }

    /// 清理依檔案的建立時間，不看檔名的時間（手機換時區後檔名時間會跳）
    func testPruneOrdersByCreationDate() throws {
        let store = BackupStore(directory: dir)
        let late = try store.write(Data([1]), kind: .auto, createdAt: date(1000), deviceName: "iPhone")
        let early = try store.write(Data([2]), kind: .auto, createdAt: date(0), deviceName: "iPhone")
        try FileManager.default.setAttributes([.creationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: late.path)
        store.prune(keep: 1, kind: .auto)
        XCTAssertEqual(store.files(kind: .auto).map(\.fileName), [early.lastPathComponent])
    }

    func testPruneKeepsProtectedFile_82c() throws {
        let store = BackupStore(directory: dir)
        var urls: [URL] = []
        for i in 0..<3 {
            urls.append(try store.write(Data([1]), kind: .beforeRestore, createdAt: date(Double(i)), deviceName: "iPhone"))
        }
        store.prune(keep: 1, kind: .beforeRestore, protecting: urls[0].lastPathComponent)
        XCTAssertEqual(Set(store.files(kind: .beforeRestore).map(\.fileName)),
                       [urls[0].lastPathComponent, urls[2].lastPathComponent])
    }

    func testUnavailableStoreDoesNotThrow_83() {
        let store = BackupStore(directory: nil)
        XCTAssertFalse(store.isAvailable)
        XCTAssertEqual(store.files(kind: .auto), [])
        XCTAssertThrowsError(try store.write(Data(), kind: .auto, createdAt: date(0), deviceName: "iPhone"))
        store.prune(keep: 7, kind: .auto)
    }

    /// 82b：檔名 Tilli-<裝置>-<種類>-yyyyMMdd_HHmmss.tilli，時間是手機所在地時區
    func testFileNamesFollowSpec_82b() throws {
        let at = date(0)
        XCTAssertEqual(BackupStore.fileName(kind: .auto, date: at, deviceName: "小美的 iPhone"),
                       "Tilli-小美的 iPhone-auto-\(stamp(at)).tilli")
        XCTAssertEqual(BackupStore.fileName(kind: .beforeRestore, date: at, deviceName: "小美的 iPhone"),
                       "Tilli-小美的 iPhone-before-restore-\(stamp(at)).tilli")
        XCTAssertEqual(BackupFileIO.shareFileName(title: BackupFileIO.fullExportTitle(deviceName: "小美的 iPhone"),
                                                  date: at),
                       "Tilli-小美的 iPhone-all-\(stamp(at)).tilli")
        XCTAssertEqual(BackupFileIO.shareFileName(title: "南港/市集", date: at), "Tilli-南港-市集-\(stamp(at)).tilli")

        // 手機所在地時區：同一個時間點在台北是 08:00，用的是 TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let local = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 15,
                                                                     hour: 8, minute: 0, second: 5)))
        XCTAssertEqual(stamp(local), "20270115_080005")
    }

    /// 佛曆、日本年號、12 小時制都不影響檔名（en_US_POSIX）
    func testFileTimestampIgnoresUserCalendar() {
        XCTAssertEqual(DateFormatter.fileTimestamp.locale.identifier, "en_US_POSIX")
        XCTAssertEqual(DateFormatter.fileTimestamp.calendar.identifier, .gregorian)
    }

    func testDeviceNameIsSanitizedForFileName() {
        let at = date(0)
        XCTAssertEqual(BackupStore.fileName(kind: .auto, date: at, deviceName: "A/B:C"), "Tilli-A-B-C-auto-\(stamp(at)).tilli")
        XCTAssertEqual(BackupStore.fileName(kind: .auto, date: at, deviceName: ".隱藏"), "Tilli-隱藏-auto-\(stamp(at)).tilli")
        XCTAssertEqual(BackupStore.fileName(kind: .auto, date: at, deviceName: "  "), "Tilli-device-auto-\(stamp(at)).tilli")
        XCTAssertEqual(BackupStore.sanitizedDeviceName("A/B:C"), "A-B-C")
    }

    func testParsesDeviceKindAndTime() {
        let parsed = BackupStore.parse(fileName: "Tilli-My-iPad-before-restore-20280101_000000.tilli")
        XCTAssertEqual(parsed?.deviceName, "My-iPad", "裝置名稱可以含「-」")
        XCTAssertEqual(parsed?.kind, .beforeRestore)
        XCTAssertEqual(BackupStore.parse(fileName: "Tilli-x-auto-auto-20280101_000000.tilli")?.deviceName, "x-auto")
        XCTAssertNil(BackupStore.parse(fileName: "Tilli-iPhone-all-20280101_000000.tilli"), "手動匯出不是 App 管的備份")
        XCTAssertNil(BackupStore.parse(fileName: "Tilli-iPhone-20280101-000000.tilli"), "舊格式不認")
        XCTAssertNil(BackupStore.parse(fileName: "Tilli--auto-20280101_000000.tilli"))
        XCTAssertNil(BackupStore.parse(fileName: "notes.txt"))
    }

    func testFilesIncludeNotDownloadedPlaceholder() throws {
        let store = BackupStore(directory: dir)
        _ = try store.write(Data([1]), kind: .auto, createdAt: date(0), deviceName: "iPhone")
        let name = "Tilli-iPad-auto-20280101_000000.tilli"
        try Data().write(to: dir.appendingPathComponent(".\(name).icloud"))
        let files = store.files(kind: .auto)
        XCTAssertEqual(files.count, 2)
        let placeholder = try XCTUnwrap(files.first { $0.deviceName == "iPad" })
        XCTAssertEqual(placeholder.fileName, name)
        XCTAssertEqual(placeholder.createdAt, BackupStore.parse(fileName: name)?.stampedAt, "佔位檔用檔名裡的時間")
    }

    /// R17：同一個 Apple ID 的兩台共用 iCloud 資料夾；自動備份只刪這台的舊檔，每台各留 7 份
    func testPruneForDeviceKeepsSevenPerDeviceAndLeavesOthers() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<9 { _ = try store.write(Data([1]), kind: .auto, createdAt: date(Double(i) * 10), deviceName: "iPhone") }
        for i in 0..<3 { _ = try store.write(Data([2]), kind: .auto, createdAt: date(Double(i) * 10 - 5), deviceName: "iPad") }

        store.prune(keep: 7, kind: .auto, deviceName: "iPhone")

        XCTAssertEqual(store.files(kind: .auto, deviceName: "iPhone").count, 7)
        XCTAssertEqual(store.files(kind: .auto, deviceName: "iPad").count, 3, "別台的備份不動")
    }

    func testPruneForDeviceMatchesSanitizedName() throws {
        let store = BackupStore(directory: dir)
        for i in 0..<3 { _ = try store.write(Data([1]), kind: .auto, createdAt: date(Double(i)), deviceName: "A/B") }
        store.prune(keep: 1, kind: .auto, deviceName: "A/B")
        XCTAssertEqual(store.files(kind: .auto).count, 1)
    }

    func testFilesIgnoreUnrelatedFiles() throws {
        let store = BackupStore(directory: dir)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("notes.txt"))
        XCTAssertEqual(store.files(kind: .auto), [])
    }
}
