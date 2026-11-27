//
//  DeviceIdentity.swift
//  Tilli
//
//  這台的裝置 ID：第一次用到時產生 UUID，存 UserDefaults。
//  裝置 ID 跟著資料走：iPhone 快速開始、iCloud 整機回復會一起帶到新手機；
//  整個 App 還原時換成備份裡的（`adopt`），新手機就是原本那台，場次照樣能管理。
//  刪 App 重裝會產生新的 ID，還原自己的備份就換回來。
//

import Foundation

enum DeviceIdentity {
    static let defaultsKey = "deviceId"

    /// 測試用：有值時 `current` 回傳它
    static var override: UUID?

    static var current: UUID { current(defaults: .standard) }

    static func current(defaults: UserDefaults) -> UUID {
        if let override { return override }
        if let stored = defaults.string(forKey: defaultsKey).flatMap(UUID.init(uuidString:)) { return stored }
        let new = UUID()
        defaults.set(new.uuidString, forKey: defaultsKey)
        return new
    }

    /// 整個 App 還原後：這台變成備份那台
    static func adopt(_ id: UUID, defaults: UserDefaults = .standard) {
        if override != nil {
            override = id
            return
        }
        defaults.set(id.uuidString, forKey: defaultsKey)
    }
}
