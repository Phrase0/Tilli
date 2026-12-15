//
//  JSONFieldCodec.swift
//  Tilli
//
//  CoreData 內以 JSON 存放的欄位的編解碼（唯一實作）。
//  解碼失敗記錄欄位名並回傳 nil，呼叫端用空值；編碼失敗記錄欄位名並回傳 nil，呼叫端不覆蓋原值。
//

import Foundation
import os

enum JSONFieldCodec {

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "Tilli",
        category: "JSONFieldCodec"
    )

    /// 沒有資料回傳 nil（不記錄）；資料損毀時記錄 `field` 並回傳 nil
    static func decode<T: Decodable>(_ type: T.Type, from data: Data?, field: String) -> T? {
        guard let data else { return nil }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            logger.error("decode failed: field=\(field, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// 編碼失敗時記錄 `field` 並回傳 nil
    static func encode<T: Encodable>(_ value: T, field: String) -> Data? {
        do {
            return try JSONEncoder().encode(value)
        } catch {
            logger.error("encode failed: field=\(field, privacy: .public) error=\(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
