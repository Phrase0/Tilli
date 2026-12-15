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
    /// 整個 App 的備份不能還原到這台（不是同一個 Apple ID 等）
    case restoreNotAllowed(RestoreCheck)
    /// 單一場次匯入：這個場次在這台已永久刪除，呼叫端沒有確認要重新匯入（不寫入任何東西）
    case eventPurged
}

enum BackupCodec {
    /// 只讀得懂這一版：比較新的 → `.newerFormat`；比較舊的不支援（App 尚未上架，不做格式轉換）→ `.unreadable`
    static let currentFormatVersion = 2
    static let fileExtension = "tilli"

    static func encode(_ snapshot: BackupSnapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, enc in
            var c = enc.singleValueContainer()
            try c.encode(dateFormatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(snapshot)
    }

    /// 格式版本比 App 新 → `.newerFormat`；比 App 舊或其他讀不懂的內容 → `.unreadable`。
    /// 先整份解碼（只解析一次 JSON）；失敗時再只讀版本號分辨是哪一種。
    static func decode(_ data: Data) throws -> BackupSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { dec in
            let c = try dec.singleValueContainer()
            let string = try c.decode(String.self)
            guard let date = parseDate(string) else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "bad date")
            }
            return date
        }
        if let snapshot = try? decoder.decode(BackupSnapshot.self, from: data) {
            let version = snapshot.manifest.formatVersion
            if version > currentFormatVersion { throw BackupError.newerFormat(version) }
            guard version == currentFormatVersion else { throw BackupError.unreadable }
            return snapshot
        }
        if let header = try? decoder.decode(Header.self, from: data),
           header.manifest.formatVersion > currentFormatVersion {
            throw BackupError.newerFormat(header.manifest.formatVersion)
        }
        throw BackupError.unreadable
    }

    /// `decode` 的結果；非 BackupError 的錯誤一律當 `.unreadable`
    static func decodeResult(_ data: Data) -> Result<BackupSnapshot, BackupError> {
        do {
            return .success(try decode(data))
        } catch let error as BackupError {
            return .failure(error)
        } catch {
            return .failure(.unreadable)
        }
    }

    private struct Header: Decodable {
        struct Manifest: Decodable { let formatVersion: Int }
        let manifest: Manifest
    }

    /// 所有日期共用一個格式化器（每個日期建一個時，大檔要十幾秒）。
    /// ISO8601DateFormatter 可跨執行緒共用，背景編碼與解碼可同時使用。
    private static let dateFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    /// 讀日期：本 App 寫出的固定格式「yyyy-MM-ddTHH:mm:ss.SSSZ」（UTC、三位毫秒）直接算，
    /// 其他寫法（時區位移等）交給 ISO8601DateFormatter（逐一解析很慢，大檔會卡好幾秒）
    static func parseDate(_ string: String) -> Date? {
        parseFixedUTC(string) ?? dateFormatter.date(from: string)
    }

    private static func parseFixedUTC(_ string: String) -> Date? {
        var utf8 = string.utf8.makeIterator()
        var bytes: [UInt8] = []
        bytes.reserveCapacity(24)
        while let b = utf8.next() {
            guard bytes.count < 24 else { return nil }
            bytes.append(b)
        }
        guard bytes.count == 24, bytes[4] == 0x2D, bytes[7] == 0x2D, bytes[10] == 0x54,
              bytes[13] == 0x3A, bytes[16] == 0x3A, bytes[19] == 0x2E, bytes[23] == 0x5A else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for i in range {
                let digit = Int(bytes[i]) - 0x30
                guard (0...9).contains(digit) else { return nil }
                value = value * 10 + digit
            }
            return value
        }
        guard let year = number(0..<4), let month = number(5..<7), let day = number(8..<10),
              let hour = number(11..<13), let minute = number(14..<16), let second = number(17..<19),
              let millisecond = number(20..<23),
              (1...12).contains(month), hour < 24, minute < 60, second < 60 else { return nil }
        let isLeap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
        let monthDays = [31, isLeap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard (1...monthDays[month - 1]).contains(day) else { return nil }

        // 西元日期 → 1970-01-01 起的天數
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yearOfEra = y - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        let days = era * 146_097 + dayOfEra - 719_468
        let totalMilliseconds = (days * 86_400 + hour * 3_600 + minute * 60 + second) * 1_000 + millisecond
        return Date(timeIntervalSince1970: Double(totalMilliseconds) / 1_000)
    }
}
