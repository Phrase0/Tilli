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

    /// 「最後一次資料變更」：資料裡最新的 updatedAt 與另外記下的變更時間（匯入）取較新者。
    /// 匯入寫進來的紀錄帶著原本的時間，只看 updatedAt 會以為沒有變更。
    static func latestChange(dataUpdatedAt: Date?, localDataChangeAt: Date?) -> Date? {
        switch (dataUpdatedAt, localDataChangeAt) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    /// 開關打開、上次備份後有更新的資料、且距離上次備份已滿一小時才備份。
    /// 沒備份過（lastBackupAt == nil）只要有資料就備份；沒有任何資料變更時不備份。
    static func shouldBackup(isEnabled: Bool, lastBackupAt: Date?,
                             latestChangeAt: Date?, now: Date) -> Bool {
        guard isEnabled, let latestChangeAt else { return false }
        guard let lastBackupAt else { return true }
        return latestChangeAt > lastBackupAt
            && now.timeIntervalSince(lastBackupAt) >= minInterval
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
