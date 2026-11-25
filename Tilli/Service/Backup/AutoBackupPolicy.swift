//
//  AutoBackupPolicy.swift
//  Tilli
//
//  自動備份的純規則：開關、什麼時候該備份、「我的」頁備份區要的狀態。
//

import Foundation

enum AutoBackupPolicy {
    /// 兩次自動備份至少相隔的秒數（一小時）
    static let minInterval: TimeInterval = 3600
    /// 自動備份、還原前備份各保留的份數（每台各算）
    static let keepCount = 7

    /// 開關打開、距離上次備份已滿一小時（沒備份過也算），才去比對內容
    static func isDue(isEnabled: Bool, lastBackupAt: Date?, now: Date) -> Bool {
        guard isEnabled else { return false }
        guard let lastBackupAt else { return true }
        return now.timeIntervalSince(lastBackupAt) >= minInterval
    }

    /// 內容跟上次備份不同才備份（spec §7.1；匯入的資料也算得到）
    static func hasChanged(contentHash: String, lastContentHash: String?) -> Bool {
        contentHash != lastContentHash
    }
}

/// 「自動備份到 iCloud」開關：存這台的 UserDefaults，不進備份檔，預設關閉。
enum AutoBackupSetting {
    static let key = "autoBackupEnabled"

    static func isEnabled(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key)
    }

    static func setEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: key)
    }
}

/// 「我的」頁備份區顯示用的狀態
struct BackupStatus: Equatable {
    let isEnabled: Bool
    let lastBackupAt: Date?
    /// 上次自動備份的檔名
    let lastBackupFileName: String?
    /// 上次還原前備份的檔名
    let lastPreRestoreFileName: String?
    let iCloudAvailable: Bool

    static func make(defaults: UserDefaults = .standard, iCloudAvailable: Bool) -> BackupStatus {
        BackupStatus(isEnabled: AutoBackupSetting.isEnabled(defaults: defaults),
                     lastBackupAt: AutoBackupScheduler.lastBackupAt(defaults: defaults),
                     lastBackupFileName: defaults.string(forKey: AutoBackupScheduler.lastBackupFileNameKey),
                     lastPreRestoreFileName: defaults.string(forKey: AutoBackupScheduler.lastPreRestoreFileNameKey),
                     iCloudAvailable: iCloudAvailable)
    }
}
