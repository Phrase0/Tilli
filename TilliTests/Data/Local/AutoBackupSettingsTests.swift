//
//  AutoBackupSettingsTests.swift
//  TilliTests
//
//  自動備份在這台的設定與紀錄（UserDefaults）：開關、上次備份、上次還原前備份、備份頁狀態。
//

import XCTest
@testable import Tilli

final class AutoBackupSettingsTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults!
    private var suiteName: String!
    private var settings: AutoBackupSettings!

    override func setUp() {
        super.setUp()
        suiteName = "AutoBackupSettingsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        settings = AutoBackupSettings(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        settings = nil
        super.tearDown()
    }

    func testDisabledByDefaultWithNoRecords() {
        XCTAssertFalse(settings.isEnabled)
        XCTAssertNil(settings.lastBackupAt)
        XCTAssertNil(settings.lastBackupFileName)
        XCTAssertNil(settings.lastContentHash)
        XCTAssertNil(settings.lastPreRestoreFileName)
    }

    func testToggleIsStoredUnderTheSameKey() {
        settings.isEnabled = true
        XCTAssertTrue(defaults.bool(forKey: "autoBackupEnabled"))
        XCTAssertTrue(AutoBackupSettings(defaults: defaults).isEnabled)

        settings.isEnabled = false
        XCTAssertFalse(AutoBackupSettings(defaults: defaults).isEnabled)
    }

    func testRecordAutoBackupStoresTimeFileNameAndHashUnderTheSameKeys() {
        settings.recordAutoBackup(at: now, fileName: "Tilli-iPhone-auto-20270115_080000.tilli", contentHash: "abc")

        XCTAssertEqual(settings.lastBackupAt, now)
        XCTAssertEqual(settings.lastBackupFileName, "Tilli-iPhone-auto-20270115_080000.tilli")
        XCTAssertEqual(settings.lastContentHash, "abc")
        XCTAssertEqual(defaults.object(forKey: "lastAutoBackupAt") as? Date, now)
        XCTAssertEqual(defaults.string(forKey: "lastAutoBackupFileName"), "Tilli-iPhone-auto-20270115_080000.tilli")
        XCTAssertEqual(defaults.string(forKey: "lastAutoBackupContentHash"), "abc")
    }

    func testRecordPreRestoreBackupStoresFileNameUnderTheSameKey() {
        settings.recordPreRestoreBackup(fileName: "Tilli-iPhone-before-restore-20270115_080000.tilli")

        XCTAssertEqual(settings.lastPreRestoreFileName, "Tilli-iPhone-before-restore-20270115_080000.tilli")
        XCTAssertEqual(defaults.string(forKey: "lastPreRestoreBackupFileName"),
                       "Tilli-iPhone-before-restore-20270115_080000.tilli")
    }

    func testStatusCombinesSettingsWithICloudAvailability() {
        XCTAssertFalse(settings.status(iCloudAvailable: true).isEnabled)

        settings.isEnabled = true
        settings.recordAutoBackup(at: now, fileName: "auto.tilli", contentHash: "h")
        settings.recordPreRestoreBackup(fileName: "before.tilli")
        let status = settings.status(iCloudAvailable: false)

        XCTAssertEqual(status, BackupStatus(isEnabled: true, lastBackupAt: now, lastBackupFileName: "auto.tilli",
                                            lastPreRestoreFileName: "before.tilli", iCloudAvailable: false))
    }
}
