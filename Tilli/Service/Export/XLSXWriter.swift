//
//  XLSXWriter.swift
//  Tilli
//
//  Excel（.xlsx）產生器：輸入「分頁 → 欄 → 列」，輸出一個 `.xlsx`。
//  內容是不壓縮的 ZIP 包著必要的 XML，文字用 inline string，沒有第三方套件。
//
//  版面：第一列是表頭（粗體、淺藍底）、凍結第一列、開啟篩選、欄寬依內容估計（中文算兩個字元寬）。
//  列有三種樣式：一般、作廢（淺紅底紅字）、合計（粗體淺灰底）。
//

import Foundation

// MARK: - 輸入

struct XLSXWorkbook {
    var sheets: [XLSXSheet]
}

struct XLSXSheet {
    var name: String
    var columns: [XLSXColumn]
    var rows: [XLSXRow]
}

struct XLSXColumn {
    enum Kind: Equatable {
        case text
        /// 長文字，欄寬固定、自動換行
        case wrappedText
        case number(decimals: Int)
        case date
        case dateTime
        case percent
    }

    var header: String
    var kind: Kind
}

struct XLSXRow {
    enum Style {
        case normal
        case voided
        case total
    }

    var cells: [XLSXCell]
    var style: Style = .normal
}

enum XLSXCell {
    case text(String)
    case number(Decimal)
    /// 整數（筆數、件數）：不跟著欄位的小數位數，USD 的 12 筆不會變成 12.00
    case integer(Int)
    /// 日期與時間（依本機時區顯示）
    case dateTime(Date)
    /// 比例（0.32 顯示成 32%）
    case percent(Decimal)
    /// 空白（保留列的底色）
    case empty
}

// MARK: - 輸出

enum XLSXWriter {

    /// 產生 `.xlsx` 的位元組
    static func data(for workbook: XLSXWorkbook) throws -> Data {
        let names = uniqueSheetNames(workbook.sheets.map(\.name))
        var styles = StyleBook()
        var sheetXML: [Data] = []
        for sheet in workbook.sheets {
            sheetXML.append(Data(worksheetXML(sheet, styles: &styles).utf8))
        }

        var entries: [ZipStoreWriter.Entry] = [
            .init(name: "[Content_Types].xml", data: Data(contentTypes(sheetCount: workbook.sheets.count).utf8)),
            .init(name: "_rels/.rels", data: Data(rootRels.utf8)),
            .init(name: "xl/workbook.xml", data: Data(workbookXML(workbook, names: names).utf8)),
            .init(name: "xl/_rels/workbook.xml.rels", data: Data(workbookRels(sheetCount: workbook.sheets.count).utf8)),
            .init(name: "xl/styles.xml", data: Data(styles.xml().utf8))
        ]
        for (index, data) in sheetXML.enumerated() {
            entries.append(.init(name: "xl/worksheets/sheet\(index + 1).xml", data: data))
        }
        return ZipStoreWriter.archive(entries)
    }

    /// 寫進暫存目錄並回傳 URL；檔名會先淨化
    static func write(_ workbook: XLSXWorkbook, fileName: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(sanitizedFileName(fileName))
        try data(for: workbook).write(to: url, options: .atomic)
        return url
    }

    // MARK: 名稱

    /// 分頁名稱：拿掉 `/ \ ? * [ ] :`、前後單引號，截成 31 個 UTF-16 單位；沒有內容時用「Sheet」。
    /// 全形的「／」可以保留。
    static func sanitizedSheetName(_ name: String) -> String {
        let forbidden = Set("/\\?*[]:")
        var cleaned = String(name.filter { !forbidden.contains($0) })
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "' "))
        var result = ""
        for character in cleaned {
            if (result + String(character)).utf16.count > 31 { break }
            result.append(character)
        }
        return result.isEmpty ? "Sheet" : result
    }

    /// 檔名：`/ : \` 換成 `-`
    static func sanitizedFileName(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-")
    }

    private static func uniqueSheetNames(_ names: [String]) -> [String] {
        var used = Set<String>()
        return names.map { raw in
            let base = sanitizedSheetName(raw)
            var candidate = base
            var counter = 2
            while used.contains(candidate.lowercased()) {
                let suffix = " \(counter)"
                var trimmed = ""
                for character in base {
                    if (trimmed + String(character) + suffix).utf16.count > 31 { break }
                    trimmed.append(character)
                }
                candidate = trimmed + suffix
                counter += 1
            }
            used.insert(candidate.lowercased())
            return candidate
        }
    }

    // MARK: 日期

    /// Excel 的日期序號（1899-12-30 起算的天數），依本機時區的牆上時間
    static func excelSerial(for date: Date) -> Double {
        let offset = Double(TimeZone.current.secondsFromGMT(for: date))
        return (date.timeIntervalSince1970 + offset) / 86_400 + 25_569
    }

    // MARK: XML 工具

    static func escape(_ text: String) -> String {
        var output = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&apos;"
            case "\t", "\n", "\r": output.unicodeScalars.append(scalar)
            default:
                // XML 1.0 不允許其他控制字元與 U+FFFE／U+FFFF
                if scalar.value >= 0x20 && scalar.value != 0xFFFE && scalar.value != 0xFFFF {
                    output.unicodeScalars.append(scalar)
                }
            }
        }
        return output
    }

    private static func columnLetters(_ index: Int) -> String {
        var number = index + 1
        var letters = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + remainder))) + letters
            number = (number - 1) / 26
        }
        return letters
    }

    private static func numberText(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).description(withLocale: Locale(identifier: "en_US_POSIX"))
    }

    // MARK: 固定的 part

    private static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    private static func contentTypes(sheetCount: Int) -> String {
        var xml = header + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        xml += "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        xml += "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        xml += "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        xml += "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        for index in 1...max(sheetCount, 1) {
            xml += "<Override PartName=\"/xl/worksheets/sheet\(index).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        return xml + "</Types>"
    }

    private static let rootRels = header
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>"
        + "</Relationships>"

    private static func workbookRels(sheetCount: Int) -> String {
        var xml = header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        for index in 1...max(sheetCount, 1) {
            xml += "<Relationship Id=\"rId\(index)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(index).xml\"/>"
        }
        xml += "<Relationship Id=\"rId\(sheetCount + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        return xml + "</Relationships>"
    }

    private static func workbookXML(_ workbook: XLSXWorkbook, names: [String]) -> String {
        var xml = header + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets>"
        for (index, name) in names.enumerated() {
            xml += "<sheet name=\"\(escape(name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }
        xml += "</sheets><definedNames>"
        for (index, sheet) in workbook.sheets.enumerated() {
            let quoted = names[index].replacingOccurrences(of: "'", with: "''")
            let last = columnLetters(max(sheet.columns.count, 1) - 1)
            xml += "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"\(index)\" hidden=\"1\">'\(escape(quoted))'!$A$1:$\(last)$\(sheet.rows.count + 1)</definedName>"
        }
        return xml + "</definedNames></workbook>"
    }

    // MARK: 分頁

    private static func worksheetXML(_ sheet: XLSXSheet, styles: inout StyleBook) -> String {
        let columnCount = max(sheet.columns.count, 1)
        let lastColumn = columnLetters(columnCount - 1)
        let lastRow = sheet.rows.count + 1

        var xml = header + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        xml += "<dimension ref=\"A1:\(lastColumn)\(lastRow)\"/>"
        xml += "<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\"/></sheetView></sheetViews>"
        xml += "<sheetFormatPr defaultRowHeight=\"15\"/>"

        if !sheet.columns.isEmpty {
            xml += "<cols>"
            for (index, width) in columnWidths(sheet).enumerated() {
                xml += "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>"
            }
            xml += "</cols>"
        }
        xml += "<sheetData>"

        // 表頭
        let headerStyle = styles.index(numFmt: .general, font: .headerBold, fill: .header, wrap: false)
        xml += "<row r=\"1\">"
        for (index, column) in sheet.columns.enumerated() {
            xml += "<c r=\"\(columnLetters(index))1\" t=\"inlineStr\" s=\"\(headerStyle)\"><is><t xml:space=\"preserve\">\(escape(column.header))</t></is></c>"
        }
        xml += "</row>"

        // 資料列
        for (rowIndex, row) in sheet.rows.enumerated() {
            let rowNumber = rowIndex + 2
            xml += "<row r=\"\(rowNumber)\">"
            for (columnIndex, column) in sheet.columns.enumerated() {
                let cell = columnIndex < row.cells.count ? row.cells[columnIndex] : .empty
                xml += cellXML(cell, column: column, row: row.style, ref: "\(columnLetters(columnIndex))\(rowNumber)", styles: &styles)
            }
            xml += "</row>"
        }
        xml += "</sheetData><autoFilter ref=\"A1:\(lastColumn)\(lastRow)\"/></worksheet>"
        return xml
    }

    private static func cellXML(_ cell: XLSXCell, column: XLSXColumn, row: XLSXRow.Style, ref: String, styles: inout StyleBook) -> String {
        let font: StyleBook.Font, fill: StyleBook.Fill
        switch row {
        case .normal: font = .normal; fill = .none
        case .voided: font = .voided; fill = .voided
        case .total: font = .bold; fill = .total
        }
        let wrap = column.kind == .wrappedText

        func style(_ format: StyleBook.NumFmt) -> Int {
            styles.index(numFmt: format, font: font, fill: fill, wrap: wrap)
        }

        switch cell {
        case .text(let text):
            return "<c r=\"\(ref)\" t=\"inlineStr\" s=\"\(style(.general))\"><is><t xml:space=\"preserve\">\(escape(text))</t></is></c>"
        case .number(let value):
            let format: StyleBook.NumFmt
            if case .number(let decimals) = column.kind { format = .decimals(max(decimals, 0)) } else { format = .decimals(0) }
            return "<c r=\"\(ref)\" s=\"\(style(format))\"><v>\(numberText(value))</v></c>"
        case .integer(let value):
            return "<c r=\"\(ref)\" s=\"\(style(.decimals(0)))\"><v>\(value)</v></c>"
        case .percent(let value):
            return "<c r=\"\(ref)\" s=\"\(style(.percent))\"><v>\(numberText(value))</v></c>"
        case .dateTime(let date):
            let format: StyleBook.NumFmt = column.kind == .date ? .date : .dateTime
            return "<c r=\"\(ref)\" s=\"\(style(format))\"><v>\(excelSerial(for: date))</v></c>"
        case .empty:
            return "<c r=\"\(ref)\" s=\"\(style(.general))\"/>"
        }
    }

    /// 欄寬（字元數）：表頭與前 200 列內容取最長，中文算兩個字元，加 2，限制在 8...60
    private static func columnWidths(_ sheet: XLSXSheet) -> [Int] {
        sheet.columns.enumerated().map { index, column in
            if column.kind == .wrappedText { return 60 }
            func width(_ text: String) -> Int {
                text.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E7F ? 2 : 1) }
            }
            var longest = width(column.header)
            for row in sheet.rows.prefix(200) where index < row.cells.count {
                switch row.cells[index] {
                case .text(let text): longest = max(longest, width(text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text))
                case .number(let value): longest = max(longest, numberText(value).count + 3)
                case .integer(let value): longest = max(longest, String(value).count + 3)
                case .percent: longest = max(longest, 5)
                case .dateTime: longest = max(longest, 16)
                case .empty: break
                }
            }
            return min(max(longest + 2, 8), 60)
        }
    }
}

// MARK: - 樣式表

/// 把「數字格式 × 字型 × 底色 × 換行」的組合登記成 `cellXfs`，同樣的組合共用同一個索引
private struct StyleBook {

    enum Font: Int { case normal = 0, headerBold = 1, voided = 2, bold = 3 }
    enum Fill: Int { case none = 0, header = 2, voided = 3, total = 4 }

    enum NumFmt: Hashable {
        case general
        case decimals(Int)
        case percent
        case date
        case dateTime
    }

    private struct Key: Hashable {
        let numFmt: NumFmt
        let font: Font
        let fill: Fill
        let wrap: Bool
    }

    private var keys: [Key] = [Key(numFmt: .general, font: .normal, fill: .none, wrap: false)]
    private var lookup: [Key: Int] = [Key(numFmt: .general, font: .normal, fill: .none, wrap: false): 0]

    mutating func index(numFmt: NumFmt, font: Font, fill: Fill, wrap: Bool) -> Int {
        let key = Key(numFmt: numFmt, font: font, fill: fill, wrap: wrap)
        if let existing = lookup[key] { return existing }
        keys.append(key)
        lookup[key] = keys.count - 1
        return keys.count - 1
    }

    /// 自訂數字格式（id 從 164 起）：用到的才寫進去
    private func customFormats() -> [(id: Int, code: String, format: NumFmt)] {
        var seen: [NumFmt] = []
        for key in keys where key.numFmt != .general && !seen.contains(key.numFmt) { seen.append(key.numFmt) }
        return seen.enumerated().map { offset, format in
            let code: String
            switch format {
            case .general: code = "General"
            case .decimals(let places): code = places == 0 ? "#,##0" : "#,##0." + String(repeating: "0", count: places)
            case .percent: code = "0%"
            case .date: code = "yyyy/mm/dd"
            case .dateTime: code = "yyyy/mm/dd hh:mm"
            }
            return (164 + offset, code, format)
        }
    }

    func xml() -> String {
        let formats = customFormats()
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">"
        if !formats.isEmpty {
            xml += "<numFmts count=\"\(formats.count)\">"
            for format in formats {
                xml += "<numFmt numFmtId=\"\(format.id)\" formatCode=\"\(XLSXWriter.escape(format.code))\"/>"
            }
            xml += "</numFmts>"
        }
        xml += "<fonts count=\"4\">"
        xml += "<font><sz val=\"11\"/><name val=\"Calibri\"/></font>"
        xml += "<font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font>"
        xml += "<font><sz val=\"11\"/><color rgb=\"FFC0392B\"/><name val=\"Calibri\"/></font>"
        xml += "<font><b/><sz val=\"11\"/><name val=\"Calibri\"/></font>"
        xml += "</fonts><fills count=\"5\">"
        xml += "<fill><patternFill patternType=\"none\"/></fill>"
        xml += "<fill><patternFill patternType=\"gray125\"/></fill>"
        xml += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFDCE6F4\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        xml += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFBE4E1\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        xml += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFEDEDF0\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        xml += "</fills><borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
        xml += "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        xml += "<cellXfs count=\"\(keys.count)\">"
        for key in keys {
            let numFmtId = formats.first { $0.format == key.numFmt }?.id ?? 0
            xml += "<xf numFmtId=\"\(numFmtId)\" fontId=\"\(key.font.rawValue)\" fillId=\"\(key.fill.rawValue)\" borderId=\"0\" xfId=\"0\""
            xml += numFmtId != 0 ? " applyNumberFormat=\"1\"" : ""
            xml += key.font != .normal ? " applyFont=\"1\"" : ""
            xml += key.fill != .none ? " applyFill=\"1\"" : ""
            if key.wrap {
                xml += " applyAlignment=\"1\"><alignment vertical=\"top\" wrapText=\"1\"/></xf>"
            } else {
                xml += "/>"
            }
        }
        xml += "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>"
        return xml
    }
}
