//
//  AutoBackupPolicy.swift
//  Tilli
//
//  自動備份的純規則：什麼時候該備份、「我的」頁備份區要的狀態。
//  開關與上次備份的紀錄由呼叫端從 `AutoBackupSettings` 讀出後傳入。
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

    /// 內容跟上次備份不同才備份（匯入的資料也算得到）
    static func hasChanged(contentHash: String, lastContentHash: String?) -> Bool {
        contentHash != lastContentHash
    }
}

/// 「我的」頁備份區顯示用的狀態（由 `AutoBackupSettings.status(iCloudAvailable:)` 組出）
struct BackupStatus: Equatable {
    let isEnabled: Bool
    let lastBackupAt: Date?
    /// 上次自動備份的檔名
    let lastBackupFileName: String?
    /// 上次還原前備份的檔名
    let lastPreRestoreFileName: String?
    let iCloudAvailable: Bool
}
