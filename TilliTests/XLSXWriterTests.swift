//
//  XLSXWriterTests.swift
//  TilliTests
//
//  Excel 產生器：ZIP 結構與 CRC、必要的 XML 檔、儲存格內容與樣式、逸出、分頁與檔名淨化、
//  凍結第一列與篩選、幣別小數位數、作廢與合計列的樣式。
//

import XCTest
@testable import Tilli

final class XLSXWriterTests: XCTestCase {

    private func workbook(_ sheets: XLSXSheet...) -> XLSXWorkbook { XLSXWorkbook(sheets: sheets) }

    private func read(_ workbook: XLSXWorkbook) throws -> XLSXTestReader {
        try XLSXTestReader(data: XLSXWriter.data(for: workbook))
    }

    private func simpleSheet(name: String = "分頁", rows: [XLSXRow] = []) -> XLSXSheet {
        XLSXSheet(name: name,
                  columns: [XLSXColumn(header: "名稱", kind: .text), XLSXColumn(header: "金額(TWD)", kind: .number(decimals: 0))],
                  rows: rows)
    }

    func testCRC32MatchesKnownVector() {
        XCTAssertEqual(ZipStoreWriter.crc32(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertEqual(ZipStoreWriter.crc32(Data()), 0)
    }

    func testZipContainsRequiredParts() throws {
        let reader = try read(workbook(simpleSheet(name: "A"), simpleSheet(name: "B")))

        XCTAssertEqual(Set(reader.entries.keys), [
            "[Content_Types].xml", "_rels/.rels", "xl/workbook.xml", "xl/_rels/workbook.xml.rels", "xl/styles.xml",
            "xl/worksheets/sheet1.xml", "xl/worksheets/sheet2.xml"
        ])
        XCTAssertEqual(reader.sheetNames(), ["A", "B"])
        XCTAssertTrue(reader.xml("[Content_Types].xml").contains("/xl/worksheets/sheet2.xml"))
    }

    func testCellsRoundTrip() throws {
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        let sheet = XLSXSheet(
            name: "資料",
            columns: [XLSXColumn(header: "文字", kind: .text), XLSXColumn(header: "金額", kind: .number(decimals: 2)),
                      XLSXColumn(header: "占比", kind: .percent), XLSXColumn(header: "時間", kind: .dateTime)],
            rows: [XLSXRow(cells: [.text("大福"), .number(Decimal(string: "1234.5")!), .percent(Decimal(string: "0.32")!), .dateTime(when)])]
        )
        let cells = try read(workbook(sheet)).cells(sheet: 0)

        XCTAssertEqual(cells["A1"]?.text, "文字")
        XCTAssertEqual(cells["A2"]?.type, "inlineStr")
        XCTAssertEqual(cells["A2"]?.text, "大福")
        XCTAssertEqual(cells["B2"]?.value, "1234.5")
        XCTAssertEqual(cells["C2"]?.value, "0.32")
        let serial = try XCTUnwrap(Double(cells["D2"]?.value ?? ""))
        XCTAssertEqual(serial, XLSXWriter.excelSerial(for: when), accuracy: 1e-9)
    }

    func testExcelSerialUsesLocalTimeOfDay() {
        var parts = DateComponents()
        parts.year = 2026; parts.month = 12; parts.day = 1; parts.hour = 15; parts.minute = 30
        let date = Calendar.current.date(from: parts)!

        // 2026-12-01 是 1899-12-30 之後第 46357 天；15:30 = 0.645833…
        XCTAssertEqual(XLSXWriter.excelSerial(for: date), 46_357 + 15.5 / 24, accuracy: 1e-6)
    }

    func testXMLEscapingAndControlCharacters() throws {
        let nasty = "A&B <x> \"q\" 'a'\n第二行 😀\u{0001}\u{0008}end"
        let cells = try read(workbook(simpleSheet(rows: [XLSXRow(cells: [.text(nasty), .number(1)])]))).cells(sheet: 0)

        XCTAssertEqual(cells["A2"]?.text, "A&B <x> \"q\" 'a'\n第二行 😀end", "不合法的控制字元拿掉，其他原樣")
    }

    func testSheetNameSanitizing() {
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("a/b\\c?d*e[f]g:h"), "abcdefgh")
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("套餐／組合（已含於商品）"), "套餐／組合（已含於商品）", "全形斜線可以保留")
        XCTAssertEqual(XLSXWriter.sanitizedSheetName(String(repeating: "長", count: 40)).utf16.count, 31)
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("///"), "Sheet")
        XCTAssertEqual(XLSXWriter.sanitizedSheetName("'名稱'"), "名稱", "前後的單引號不能用")
    }

    func testDuplicateSheetNamesAreMadeUnique() throws {
        let reader = try read(workbook(simpleSheet(name: "同名"), simpleSheet(name: "同名"), simpleSheet(name: "a/同名")))

        XCTAssertEqual(Set(reader.sheetNames()).count, 3)
    }

    func testFileNameSanitizing() {
        XCTAssertEqual(XLSXWriter.sanitizedFileName("交易明細_場次/一:二\\三_20261201.xlsx"), "交易明細_場次-一-二-三_20261201.xlsx")
    }

    func testFreezeAndAutoFilterPresent() throws {
        let rows = (0..<3).map { XLSXRow(cells: [.text("x\($0)"), .number(Decimal($0))]) }
        let reader = try read(workbook(simpleSheet(rows: rows)))
        let sheet = reader.xml("xl/worksheets/sheet1.xml")

        XCTAssertTrue(sheet.contains("<pane ySplit=\"1\""))
        XCTAssertTrue(sheet.contains("state=\"frozen\""))
        XCTAssertTrue(sheet.contains("<autoFilter ref=\"A1:B4\""))
        XCTAssertTrue(reader.xml("xl/workbook.xml").contains("_xlnm._FilterDatabase"))
        XCTAssertTrue(reader.xml("xl/workbook.xml").contains("$A$1:$B$4"))
    }

    func testDecimalsFollowColumnKind() throws {
        let sheet = XLSXSheet(
            name: "幣別",
            columns: [XLSXColumn(header: "JPY", kind: .number(decimals: 0)), XLSXColumn(header: "USD", kind: .number(decimals: 2))],
            rows: [XLSXRow(cells: [.number(1500), .number(Decimal(string: "12.5")!)])]
        )
        let reader = try read(workbook(sheet))
        let cells = reader.cells(sheet: 0)
        let xfs = reader.cellXfs
        let formats = reader.numFmts

        XCTAssertEqual(formats[xfs[cells["A2"]!.style].numFmtId], "#,##0")
        XCTAssertEqual(formats[xfs[cells["B2"]!.style].numFmtId], "#,##0.00")
    }

    func testVoidedAndTotalRowsUseDifferentStyles() throws {
        let rows = [
            XLSXRow(cells: [.text("正常"), .number(10)]),
            XLSXRow(cells: [.text("作廢"), .number(20)], style: .voided),
            XLSXRow(cells: [.text("合計"), .number(30)], style: .total)
        ]
        let reader = try read(workbook(simpleSheet(rows: rows)))
        let cells = reader.cells(sheet: 0)
        let xfs = reader.cellXfs
        let normal = xfs[cells["B2"]!.style], voided = xfs[cells["B3"]!.style], total = xfs[cells["B4"]!.style]

        XCTAssertNotEqual(normal.fillId, voided.fillId)
        XCTAssertNotEqual(voided.fillId, total.fillId)
        XCTAssertNotEqual(normal.fontId, voided.fontId)
        XCTAssertEqual(normal.numFmtId, voided.numFmtId, "只換底色與字色，數字格式不變")
        XCTAssertNotEqual(xfs[cells["A1"]!.style].fillId, normal.fillId, "表頭有自己的底色")
    }

    func testEmptyCellsKeepTheRowStyleSoVoidedRowsAreFilledEdgeToEdge() throws {
        let rows = [XLSXRow(cells: [.text("作廢"), .empty], style: .voided)]
        let cells = try read(workbook(simpleSheet(rows: rows))).cells(sheet: 0)

        XCTAssertNotNil(cells["B2"])
        XCTAssertNil(cells["B2"]?.value)
    }

    func testEmptySheetStillValid() throws {
        let reader = try read(workbook(simpleSheet(rows: [])))
        let sheet = reader.xml("xl/worksheets/sheet1.xml")

        XCTAssertTrue(sheet.contains("<autoFilter ref=\"A1:B1\""))
        XCTAssertEqual(reader.cells(sheet: 0)["A1"]?.text, "名稱")
    }

    func testIntegerCellIgnoresTheColumnDecimals() throws {
        let sheet = XLSXSheet(name: "筆數", columns: [XLSXColumn(header: "USD", kind: .number(decimals: 2))],
                              rows: [XLSXRow(cells: [.integer(12)])])
        let reader = try read(workbook(sheet))
        let cell = reader.cells(sheet: 0)["A2"]!

        XCTAssertEqual(reader.numFmts[reader.cellXfs[cell.style].numFmtId], "#,##0")
        XCTAssertEqual(cell.value, "12")
    }

    func testSheetWithoutColumnsWritesNoEmptyColsElement() throws {
        let reader = try read(workbook(XLSXSheet(name: "空", columns: [], rows: [])))
        let sheet = reader.xml("xl/worksheets/sheet1.xml")

        XCTAssertFalse(sheet.contains("<cols>"))
        XCTAssertTrue(sheet.contains("<sheetData>"))
    }

    func testWriteCreatesAReadableFileWithSanitizedName() throws {
        let url = try XLSXWriter.write(workbook(simpleSheet(rows: [XLSXRow(cells: [.text("x"), .number(1)])])), fileName: "報表_場次/一.xlsx")
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertEqual(url.lastPathComponent, "報表_場次-一.xlsx")
        let reader = try XLSXTestReader(data: Data(contentsOf: url))
        XCTAssertEqual(reader.sheetNames(), ["分頁"])
    }

    func testWrappedTextColumnWrapsAndWideColumnsStayBounded() throws {
        let sheet = XLSXSheet(
            name: "說明",
            columns: [XLSXColumn(header: "欄位", kind: .text), XLSXColumn(header: "意思", kind: .wrappedText)],
            rows: [XLSXRow(cells: [.text("x"), .text(String(repeating: "很長的說明", count: 40))])]
        )
        let reader = try read(workbook(sheet))
        let xfs = reader.cellXfs
        let cells = reader.cells(sheet: 0)

        XCTAssertTrue(xfs[cells["B2"]!.style].wrapText)
        XCTAssertFalse(xfs[cells["A2"]!.style].wrapText)
        let widths = reader.xml("xl/worksheets/sheet1.xml").components(separatedBy: "width=\"").dropFirst().compactMap { Double($0.prefix { $0 != "\"" }) }
        XCTAssertTrue(widths.allSatisfy { $0 <= 60 })
    }
}
