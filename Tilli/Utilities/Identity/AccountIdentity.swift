//
//  AccountIdentity.swift
//  Tilli
//
//  帳號代碼：iCloud 鍵值儲存裡的一組隨機 UUID，同一個 Apple ID 的手機自動共享，
//  整個 App 的備份綁 Apple ID：備份記下其中一個，只有認得它的手機（同一個 Apple ID）才能還原。
//  - 存「一組」而不是一個：新手機還沒同步就產生了自己的代碼時，同步後兩邊合併（`mergeFromStore`），
//    兩個代碼都認得，不會互相蓋掉。
//  - 沒開 iCloud 雲碟（`ubiquityIdentityToken == nil`）時當作沒有代碼，不產生只存在本機的代碼；
//    這時不能手動匯出整個 App。
//  - UserDefaults 也存一份（`knownCodesKey`），同步過一次之後沒網路也比對得到。
//  鍵值儲存在手機上有本機副本，同步過一次之後沒網路也讀得到。
//

import Foundation

enum AccountIdentity {
    static let storeKey = "tilliAccountCodes"
    static let knownCodesKey = "accountCodesKnown"
    static let primaryKey = "accountCodePrimary"

    /// 測試用：有值時當作這台認得的代碼（空集合 = 沒開 iCloud 雲碟），不碰真的 iCloud
    static var override: Set<UUID>?

    private static var isICloudAvailable: Bool { FileManager.default.ubiquityIdentityToken != nil }

    /// 這台認得的所有代碼（iCloud 與本機合併）；沒開 iCloud 雲碟時為空
    static func knownCodes(defaults: UserDefaults = .standard) -> Set<UUID> {
        if let override { return override }
        guard isICloudAvailable else { return [] }
        let merged = storedCodes().union(cachedCodes(defaults: defaults))
        save(merged, defaults: defaults)
        return merged
    }

    /// 本機記的代碼
    static func cachedCodes(defaults: UserDefaults = .standard) -> Set<UUID> {
        Set((defaults.stringArray(forKey: knownCodesKey) ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// 匯出時寫進 manifest 的代碼：沿用這台用過的；`createIfMissing` 時沒有就產生一個；沒開 iCloud 雲碟時為 nil
    static func exportCode(createIfMissing: Bool = true, defaults: UserDefaults = .standard) -> UUID? {
        if let override { return override.min { $0.uuidString < $1.uuidString } }
        guard isICloudAvailable else { return nil }
        let known = knownCodes(defaults: defaults)
        if let primary = defaults.string(forKey: primaryKey).flatMap(UUID.init(uuidString:)), known.contains(primary) {
            return primary
        }
        if let existing = known.min(by: { $0.uuidString < $1.uuidString }) {
            defaults.set(existing.uuidString, forKey: primaryKey)
            return existing
        }
        guard createIfMissing else { return nil }
        let new = UUID()
        save([new], defaults: defaults)
        defaults.set(new.uuidString, forKey: primaryKey)
        return new
    }

    /// App 啟動時：請系統同步，並在別台改了代碼時合併兩邊
    static func startSync(defaults: UserDefaults = .standard) {
        guard override == nil, isICloudAvailable else { return }
        NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
                                               object: NSUbiquitousKeyValueStore.default, queue: .main) { _ in
            _ = knownCodes(defaults: defaults)
        }
        NSUbiquitousKeyValueStore.default.synchronize()
        _ = knownCodes(defaults: defaults)
    }

    private static func storedCodes() -> Set<UUID> {
        let raw = NSUbiquitousKeyValueStore.default.array(forKey: storeKey) as? [String] ?? []
        return Set(raw.compactMap(UUID.init(uuidString:)))
    }

    /// 寫回本機，iCloud 少了就補上（只增不減）
    private static func save(_ codes: Set<UUID>, defaults: UserDefaults) {
        let stored = storedCodes()
        let all = codes.union(stored)
        defaults.set(all.map(\.uuidString).sorted(), forKey: knownCodesKey)
        guard isICloudAvailable, all != stored else { return }
        let store = NSUbiquitousKeyValueStore.default
        store.set(all.map(\.uuidString).sorted(), forKey: storeKey)
        store.synchronize()
    }
}

/// 整個 App 的備份能不能還原到這台：這台自己匯出的，或同一個 Apple ID 的
enum RestoreCheck: Equatable {
    case allowed
    /// 備份屬於別的 Apple ID
    case differentAccount
    /// 這台沒有代碼（沒開 iCloud 雲碟、還沒同步）
    case thisDeviceUnverified
    /// 備份沒有代碼（不是這台匯出的，也沒有帳號代碼）
    case sourceHasNoAccount

    /// 這台自己匯出的（裝置 ID 相同）一律可以；否則帳號代碼要在這台認得的那組裡
    static func check(fileDeviceId: UUID?, fileAccount: UUID?, thisDevice: UUID, thisAccounts: Set<UUID>) -> RestoreCheck {
        if fileDeviceId == thisDevice { return .allowed }
        guard let fileAccount else { return .sourceHasNoAccount }
        guard !thisAccounts.isEmpty else { return .thisDeviceUnverified }
        return thisAccounts.contains(fileAccount) ? .allowed : .differentAccount
    }
}
