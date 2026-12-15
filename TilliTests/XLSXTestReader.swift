//
//  XLSXTestReader.swift
//  TilliTests
//
//  測試用的簡易 `.xlsx` 讀取器：解 store 方式的 ZIP、讀分頁名稱、儲存格與樣式。
//  只為驗證 `XLSXWriter` 的輸出，不是通用讀取器。
//

import Foundation
@testable import Tilli

final class XLSXTestReader {

    struct Cell: Equatable {
        let type: String?     // inlineStr 或 nil（數字）
        let style: Int
        let text: String?     // inlineStr 的文字
        let value: String?    // <v> 的內容
    }

    struct Xf: Equatable {
        let numFmtId: Int
        let fontId: Int
        let fillId: Int
        let wrapText: Bool
    }

    let entries: [String: Data]

    init(data: Data) throws {
        entries = try Self.unzip(data)
    }

    func xml(_ part: String) -> String {
        String(data: entries[part] ?? Data(), encoding: .utf8) ?? ""
    }

    // MARK: - ZIP（store）

    private static func u16(_ d: Data, _ o: Int) -> Int { Int(d[o]) | Int(d[o + 1]) << 8 }
    private static func u32(_ d: Data, _ o: Int) -> Int { u16(d, o) | u16(d, o + 2) << 16 }

    private static func unzip(_ data: Data) throws -> [String: Data] {
        let bytes = Data(data)
        guard bytes.count >= 22 else { throw NSError(domain: "zip", code: 1) }
        var eocd = -1
        var i = bytes.count - 22
        while i >= 0 {
            if u32(bytes, i) == 0x06054b50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw NSError(domain: "zip", code: 2) }
        let count = u16(bytes, eocd + 10)
        var offset = u32(bytes, eocd + 16)
        var result: [String: Data] = [:]
        for _ in 0..<count {
            guard u32(bytes, offset) == 0x02014b50 else { throw NSError(domain: "zip", code: 3) }
            let method = u16(bytes, offset + 10)
            let crc = u32(bytes, offset + 16)
            let size = u32(bytes, offset + 24)
            let nameLength = u16(bytes, offset + 28)
            let extraLength = u16(bytes, offset + 30)
            let commentLength = u16(bytes, offset + 32)
            let localOffset = u32(bytes, offset + 42)
            let name = String(data: bytes.subdata(in: offset + 46 ..< offset + 46 + nameLength), encoding: .utf8) ?? ""
            guard method == 0 else { throw NSError(domain: "zip", code: 4) }
            let localNameLength = u16(bytes, localOffset + 26)
            let localExtraLength = u16(bytes, localOffset + 28)
            let start = localOffset + 30 + localNameLength + localExtraLength
            let body = bytes.subdata(in: start ..< start + size)
            guard Int(ZipStoreWriter.crc32(body)) == crc else { throw NSError(domain: "zip", code: 5) }
            result[name] = body
            offset += 46 + nameLength + extraLength + commentLength
        }
        return result
    }

    // MARK: - 工作簿

    func sheetNames() -> [String] {
        let parser = Parser { name, attrs, _ in name == "sheet" ? attrs["name"] : nil }
        parser.run(entries["xl/workbook.xml"] ?? Data())
        return parser.collected
    }

    func cells(sheet index: Int) -> [String: Cell] {
        let data = entries["xl/worksheets/sheet\(index + 1).xml"] ?? Data()
        let reader = SheetReader()
        let xml = XMLParser(data: data)
        xml.delegate = reader
        xml.parse()
        return reader.cells
    }

    var numFmts: [Int: String] {
        let parser = Parser { name, attrs, _ in
            name == "numFmt" ? "\(attrs["numFmtId"] ?? ""):\(attrs["formatCode"] ?? "")" : nil
        }
        parser.run(entries["xl/styles.xml"] ?? Data())
        var map: [Int: String] = [:]
        for item in parser.collected {
            let parts = item.split(separator: ":", maxSplits: 1).map(String.init)
            if parts.count == 2, let id = Int(parts[0]) { map[id] = parts[1] }
        }
        return map
    }

    var cellXfs: [Xf] {
        let reader = StylesReader()
        let xml = XMLParser(data: entries["xl/styles.xml"] ?? Data())
        xml.delegate = reader
        xml.parse()
        return reader.xfs
    }

    // MARK: - XMLParser 小幫手

    private final class Parser: NSObject, XMLParserDelegate {
        private let pick: (String, [String: String], String) -> String?
        private(set) var collected: [String] = []
        init(pick: @escaping (String, [String: String], String) -> String?) { self.pick = pick }
        func run(_ data: Data) {
            let xml = XMLParser(data: data)
            xml.delegate = self
            xml.parse()
        }
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if let item = pick(elementName, attributeDict, "") { collected.append(item) }
        }
    }

    private final class SheetReader: NSObject, XMLParserDelegate {
        var cells: [String: Cell] = [:]
        private var ref = "", type: String?, style = 0
        private var text: String?, value: String?, buffer = "", inCell = false
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if elementName == "c" {
                inCell = true
                ref = attributeDict["r"] ?? ""
                type = attributeDict["t"]
                style = Int(attributeDict["s"] ?? "0") ?? 0
                text = nil; value = nil
            }
            buffer = ""
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { buffer += string }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if elementName == "t" && inCell { text = (text ?? "") + buffer }
            if elementName == "v" && inCell { value = buffer }
            if elementName == "c" {
                cells[ref] = Cell(type: type, style: style, text: text, value: value)
                inCell = false
            }
        }
    }

    private final class StylesReader: NSObject, XMLParserDelegate {
        var xfs: [Xf] = []
        private var inCellXfs = false
        private var current: (Int, Int, Int)?
        private var wrap = false
        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
            if elementName == "cellXfs" { inCellXfs = true }
            if inCellXfs && elementName == "xf" {
                current = (Int(attributeDict["numFmtId"] ?? "0") ?? 0, Int(attributeDict["fontId"] ?? "0") ?? 0, Int(attributeDict["fillId"] ?? "0") ?? 0)
                wrap = false
            }
            if inCellXfs && elementName == "alignment" { wrap = attributeDict["wrapText"] == "1" }
        }
        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if elementName == "cellXfs" { inCellXfs = false }
            if inCellXfs && elementName == "xf", let current {
                xfs.append(Xf(numFmtId: current.0, fontId: current.1, fillId: current.2, wrapText: wrap))
            }
        }
    }
}
