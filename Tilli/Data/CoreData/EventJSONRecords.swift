//
//  EventJSONRecords.swift
//  Tilli
//
//  場次內以 JSON 存放的折扣的讀取（唯一實作）。
//  刪除折扣時直接從 JSON 拿掉，不留刪除標記（設定整份跟著擁有者，合併時整份採用一邊，不需要刪除標記）。
//

import Foundation

enum EventJSONRecords {

    /// 解碼；沒有資料或解碼失敗回傳空陣列（失敗時記錄 `field`）
    static func decode<T: Decodable>(_ type: T.Type, from data: Data?, field: String) -> [T] {
        JSONFieldCodec.decode([T].self, from: data, field: field) ?? []
    }
}

extension CDEventEntity {
    /// 場次的折扣
    var activeDiscounts: [DiscountModel] { EventJSONRecords.decode(DiscountModel.self, from: discountsData, field: "event.discountsData") }
}
