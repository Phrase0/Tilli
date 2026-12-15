//
//  DeviceNameViewModel.swift
//  Tilli
//
//  收銀裝置名稱的編輯頁、匯入匯出前的必填視窗共用；「收銀裝置：<名稱>」標示只讀 `savedName`。
//  讀寫都經 `DeviceName`，這裡不碰 UserDefaults key。
//

import UIKit

@MainActor
final class DeviceNameViewModel: ObservableObject {

    enum Mode {
        /// 「我的」頁的編輯：設定過名稱就帶入，留空儲存會回到裝置型號
        case edit
        /// 匯入、匯出前的必填視窗：從空白開始，沒填不能儲存
        case required
    }

    /// 輸入欄的文字
    @Published var name: String

    private let mode: Mode
    private let defaults: UserDefaults
    /// 裝置型號（iPhone／iPad）：沒設定名稱時的預設值，也是編輯欄位的提示文字
    let deviceModel: String

    /// `deviceModel` 為 nil 時用這台的型號（`UIDevice.current.model`）
    init(mode: Mode, defaults: UserDefaults = .standard, deviceModel: String? = nil) {
        let deviceModel = deviceModel ?? UIDevice.current.model
        self.mode = mode
        self.defaults = defaults
        self.deviceModel = deviceModel
        switch mode {
        case .edit:
            name = DeviceName.isCustomized(defaults: defaults)
                ? DeviceName.current(defaults: defaults, model: deviceModel)
                : ""
        case .required:
            name = ""
        }
    }

    /// 目前的收銀裝置名稱（沒設定時是裝置型號）
    var currentName: String {
        DeviceName.current(defaults: defaults, model: deviceModel)
    }

    /// 設定過的名稱；沒設定過為 nil（「收銀裝置：<名稱>」只在設定過時顯示，每次讀都是目前的設定）
    static func savedName(defaults: UserDefaults = .standard, deviceModel: String? = nil) -> String? {
        guard DeviceName.isCustomized(defaults: defaults) else { return nil }
        return DeviceName.current(defaults: defaults, model: deviceModel ?? UIDevice.current.model)
    }

    /// 必填視窗的儲存按鈕：去掉頭尾空白後有字才能按
    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 儲存。編輯頁：空白會移除設定（回到裝置型號），一律回傳 true；
    /// 必填視窗：空白不儲存、回傳 false。
    @discardableResult
    func save() -> Bool {
        switch mode {
        case .edit:
            DeviceName.set(name, defaults: defaults)
            return true
        case .required:
            guard canSave else { return false }
            DeviceName.set(name, defaults: defaults)
            return true
        }
    }
}
