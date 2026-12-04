//
//  DeviceName.swift
//  Tilli
//
//  收銀裝置名稱：交易、作廢、庫存異動寫入時記下是哪台裝置收的（快照，改名不影響舊紀錄）。
//  沒設定（或設成空白）時用裝置型號（iPhone／iPad）。
//

import UIKit

enum DeviceName {
    static let defaultsKey = "deviceName"

    /// 目前的收銀裝置名稱：使用者設定的名稱，沒有就用裝置型號
    static func current(defaults: UserDefaults = .standard,
                        model: String = UIDevice.current.model) -> String {
        customName(defaults: defaults) ?? model
    }

    /// 設定名稱。去掉頭尾空白（含全形）後為空就移除設定，回到預設
    static func set(_ name: String, defaults: UserDefaults = .standard) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(trimmed, forKey: defaultsKey)
        }
    }

    /// 使用者是否設定過自己的名稱
    static func isCustomized(defaults: UserDefaults = .standard) -> Bool {
        customName(defaults: defaults) != nil
    }

    /// 同場次的紀錄裡有兩個以上不同的（非空）裝置名稱才需要顯示裝置名稱
    static func showsDeviceNames(_ names: [String]) -> Bool {
        Set(names.filter { !$0.isEmpty }).count >= 2
    }

    private static func customName(defaults: UserDefaults) -> String? {
        guard let stored = defaults.string(forKey: defaultsKey),
              !stored.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return stored
    }
}
