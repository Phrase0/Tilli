//
//  ZipStoreWriter.swift
//  Tilli
//
//  最小的 ZIP 寫入：每個檔案用 store 方式（不壓縮），CRC32 自己算。只給 `XLSXWriter` 用。
//  時間欄位固定（1980-01-01），同樣的內容永遠產生同樣的位元組。
//

import Foundation

enum ZipStoreWriter {

    struct Entry {
        let name: String
        let data: Data
    }

    /// 把檔案依序包成一個 ZIP
    static func archive(_ entries: [Entry]) -> Data {
        var output = Data()
        var central = Data()

        for entry in entries {
            let name = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let offset = UInt32(output.count)

            // Local file header
            output.append(u32(0x04034b50))
            output.append(u16(20))                       // 解壓縮所需版本
            output.append(u16(0x0800))                   // 旗標：檔名是 UTF-8
            output.append(u16(0))                        // 壓縮方式：store
            output.append(u16(0))                        // 時間
            output.append(u16(0x0021))                   // 日期：1980-01-01
            output.append(u32(crc))
            output.append(u32(UInt32(entry.data.count))) // 壓縮後大小
            output.append(u32(UInt32(entry.data.count))) // 原始大小
            output.append(u16(UInt16(name.count)))
            output.append(u16(0))                        // extra 長度
            output.append(name)
            output.append(entry.data)

            // Central directory header
            central.append(u32(0x02014b50))
            central.append(u16(20))                      // 製作版本
            central.append(u16(20))
            central.append(u16(0x0800))
            central.append(u16(0))
            central.append(u16(0))
            central.append(u16(0x0021))
            central.append(u32(crc))
            central.append(u32(UInt32(entry.data.count)))
            central.append(u32(UInt32(entry.data.count)))
            central.append(u16(UInt16(name.count)))
            central.append(u16(0))                       // extra
            central.append(u16(0))                       // comment
            central.append(u16(0))                       // 起始磁碟
            central.append(u16(0))                       // 內部屬性
            central.append(u32(0))                       // 外部屬性
            central.append(u32(offset))
            central.append(name)
        }

        let centralOffset = UInt32(output.count)
        output.append(central)

        // End of central directory
        output.append(u32(0x06054b50))
        output.append(u16(0))
        output.append(u16(0))
        output.append(u16(UInt16(entries.count)))
        output.append(u16(UInt16(entries.count)))
        output.append(u32(UInt32(central.count)))
        output.append(u32(centralOffset))
        output.append(u16(0))
        return output
    }

    // MARK: - CRC32

    private static let table: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = value & 1 == 1 ? (0xEDB88320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    // MARK: - 小端序

    private static func u16(_ value: UInt16) -> Data {
        Data([UInt8(value & 0xFF), UInt8(value >> 8)])
    }

    private static func u32(_ value: UInt32) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)])
    }
}
