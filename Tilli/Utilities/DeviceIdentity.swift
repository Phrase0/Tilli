//
//  DeviceIdentity.swift
//  Tilli
//
//  這台的裝置 ID（spec §9.2）：第一次用到時產生 UUID，存 Keychain，設為「只限這台裝置」。
//  換新手機時不會被 iPhone 備份帶過去（放 UserDefaults 會被帶過去，兩台變成同一個 ID）。
//  刪 App 重裝通常還在，但 Apple 不保證；不在時會產生新的 ID，場次用「改由這台管理」拿回來（§9.6）。
//

import Foundation
import Security

enum DeviceIdentity {
    private static let service = "com.little.neroli.studio.Tilli.deviceIdentity"
    private static let account = "deviceId"
    private static let lock = NSLock()
    private static var cached: UUID?

    /// 測試用：有值時 `current` 回傳它
    static var override: UUID?

    static var current: UUID {
        if let override { return override }
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        let id = read() ?? {
            let new = UUID()
            write(new)
            return new
        }()
        cached = id
        return id
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    private static func read() -> UUID? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let string = String(data: data, encoding: .utf8) else { return nil }
        return UUID(uuidString: string)
    }

    /// 寫入失敗只印出來：這次執行仍用記憶體裡的 ID
    private static func write(_ id: UUID) {
        var item = baseQuery
        item[kSecValueData as String] = Data(id.uuidString.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess { print("DeviceIdentity 寫入 Keychain 失敗: \(status)") }
    }
}
