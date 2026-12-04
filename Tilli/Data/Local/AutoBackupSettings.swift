//
//  AutoBackupSettings.swift
//  Tilli
//
//  自動備份在這台的設定與紀錄：「自動備份到 iCloud」開關（預設關閉）、上次自動備份的時間／檔名／內容雜湊、
//  上次還原前備份的檔名。只存 UserDefaults，不進備份檔。
//  判斷該不該備份的規則在 `AutoBackupPolicy`（純函式，吃這裡讀出的值）。
//

import Foundation

struct AutoBackupSettings {
    static let enabledKey = "autoBackupEnabled"
    static let lastBackupAtKey = "lastAutoBackupAt"
    static let lastBackupFileNameKey = "lastAutoBackupFileName"
    /// 上次自動備份的內容雜湊（不含建立時間等 manifest 欄位）
    static let lastContentHashKey = "lastAutoBackupContentHash"
    /// 上次還原前備份的檔名（匯入流程寫入）
    static let lastPreRestoreFileNameKey = "lastPreRestoreBackupFileName"

    /// App 用 `.standard`；測試傳入獨立的 suite
    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 「自動備份到 iCloud」開關
    var isEnabled: Bool {
        get { defaults.bool(forKey: Self.enabledKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    var lastBackupAt: Date? { defaults.object(forKey: Self.lastBackupAtKey) as? Date }
    var lastBackupFileName: String? { defaults.string(forKey: Self.lastBackupFileNameKey) }
    var lastContentHash: String? { defaults.string(forKey: Self.lastContentHashKey) }
    var lastPreRestoreFileName: String? { defaults.string(forKey: Self.lastPreRestoreFileNameKey) }

    /// 自動備份寫好後記下時間、檔名、內容雜湊
    func recordAutoBackup(at date: Date, fileName: String, contentHash: String) {
        defaults.set(date, forKey: Self.lastBackupAtKey)
        defaults.set(fileName, forKey: Self.lastBackupFileNameKey)
        defaults.set(contentHash, forKey: Self.lastContentHashKey)
    }

    /// 還原前備份寫好後記下檔名（備份頁顯示）
    func recordPreRestoreBackup(fileName: String) {
        defaults.set(fileName, forKey: Self.lastPreRestoreFileNameKey)
    }

    /// 「我的」頁備份區顯示用的狀態
    func status(iCloudAvailable: Bool) -> BackupStatus {
        BackupStatus(isEnabled: isEnabled,
                     lastBackupAt: lastBackupAt,
                     lastBackupFileName: lastBackupFileName,
                     lastPreRestoreFileName: lastPreRestoreFileName,
                     iCloudAvailable: iCloudAvailable)
    }
}
