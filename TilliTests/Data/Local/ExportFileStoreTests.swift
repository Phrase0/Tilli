//
//  ExportFileStoreTests.swift
//  TilliTests
//
//  交給分享面板的匯出暫存檔：檔名淨化、內容、刪除。
//

import XCTest
@testable import Tilli

final class ExportFileStoreTests: XCTestCase {

    func testWriteTemporaryUsesSanitizedNameAndKeepsBytes() throws {
        let data = Data([1, 2, 3])
        let unique = UUID().uuidString
        let url = try ExportFileStore.writeTemporary(data, fileName: "報表_場次/一:二-\(unique).xlsx")
        defer { ExportFileStore.remove(url) }

        XCTAssertEqual(url.lastPathComponent, "報表_場次-一-二-\(unique).xlsx")
        XCTAssertEqual(url.deletingLastPathComponent().standardizedFileURL,
                       FileManager.default.temporaryDirectory.standardizedFileURL)
        XCTAssertEqual(try Data(contentsOf: url), data)
    }

    func testRemoveDeletesTheFile() throws {
        let url = try ExportFileStore.writeTemporary(Data([9]), fileName: "ExportFileStoreTests-\(UUID().uuidString).xlsx")
        ExportFileStore.remove(url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
