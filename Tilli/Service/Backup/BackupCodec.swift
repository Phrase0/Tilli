//
//  BackupCodec.swift
//  Tilli
//
//  .tilli 備份檔的編解碼：單一 JSON 檔，日期為 ISO 8601（含毫秒）。
//

import Foundation

enum BackupError: Error, Equatable {
    case unreadable
    case newerFormat(Int)
    case writeFailed
    /// 單一場次覆蓋：檔案裡沒有要覆蓋的那個場次（不寫入任何東西）
    case eventNotInFile
}

enum BackupCodec {
    static let currentFormatVersion = 1
    static let fileExtension = "tilli"

    static func encode(_ snapshot: BackupSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(makeFormatter().string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    /// 格式版本比 App 新 → `.newerFormat`；其他讀不懂的內容 → `.unreadable`
    static func decode(_ data: Data) throws -> BackupSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            let string = try c.decode(String.self)
            guard let date = makeFormatter().date(from: string) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad date")
            }
            return date
        }
        guard let header = try? decoder.decode(Header.self, from: data) else {
            throw BackupError.unreadable
        }
        if header.manifest.formatVersion > currentFormatVersion {
            throw BackupError.newerFormat(header.manifest.formatVersion)
        }
        do {
            return try decoder.decode(BackupSnapshot.self, from: data)
        } catch {
            throw BackupError.unreadable
        }
    }

    private struct Header: Decodable {
        struct Manifest: Decodable { let formatVersion: Int }
        let manifest: Manifest
    }

    private static func makeFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }
}
