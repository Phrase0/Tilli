//
//  POSLayoutPreference.swift
//  Tilli
//
//  收銀頁商品的網格／列表（這台的偏好，所有場次共用）：只存 UserDefaults，不進備份。沒有紀錄時用列表。
//

import Foundation

/// 收銀頁商品的排列方式；`rawValue` 就是存進 UserDefaults 的值
enum ProductLayoutMode: String, Codable {
    case list
    case grid
}

enum POSLayoutPreference {
    static let key = "ProductLayoutMode"

    static func load(defaults: UserDefaults = .standard) -> ProductLayoutMode {
        defaults.string(forKey: key).flatMap(ProductLayoutMode.init(rawValue:)) ?? .list
    }

    static func save(_ mode: ProductLayoutMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
    }
}
