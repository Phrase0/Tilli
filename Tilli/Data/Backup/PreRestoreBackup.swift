//
//  PreRestoreBackup.swift
//  Tilli
//
//  匯入寫入前，把這台目前的資料備份一份（檔名 Tilli-<裝置>-before-restore-<時間>.tilli）：
//  只寫本機 Documents/，不寫 iCloud；不產生帳號代碼（只在這台用）。
//  保留 7 份，不刪正在匯入的檔；寫好記下檔名給備份頁顯示（`AutoBackupSettings`）。
//  讀資料在主執行緒（exporter 的 viewContext），編碼與寫檔在背景。
//

import Foundation

struct PreRestoreBackup {
    let exporter: BackupExporter
    /// 寫的位置（本機 Documents/）
    let store: BackupStore
    /// App 用 `.standard`；測試傳入獨立的 suite（裝置名稱、帳號代碼、檔名紀錄都從這裡讀寫）
    let defaults: UserDefaults

    /// 寫入成功回傳 true；本機寫不進去回傳 false（呼叫端就不匯入）。
    /// `protecting` 是正在匯入的檔名：清理舊檔時不刪它。
    @MainActor
    func write(at date: Date, protecting: String?) async -> Bool {
        let current: BackupSnapshot
        let deviceName = DeviceName.current(defaults: defaults)
        do {
            current = try exporter.snapshot(scope: .full, deviceName: deviceName,
                                            appVersion: Bundle.main.appVersion, now: date,
                                            accountCode: AccountIdentity.exportCode(createIfMissing: false,
                                                                                    defaults: defaults))
        } catch {
            return false
        }
        let local = store
        let written: String? = await Task.detached(priority: .userInitiated) {
            let url: URL
            do {
                let data = try BackupCodec.encode(current)
                url = try local.write(data, kind: .beforeRestore, createdAt: date, deviceName: deviceName)
            } catch {
                return nil
            }
            local.prune(keep: AutoBackupPolicy.keepCount, kind: .beforeRestore, protecting: protecting)
            return url.lastPathComponent
        }.value
        guard let written else { return false }
        AutoBackupSettings(defaults: defaults).recordPreRestoreBackup(fileName: written)
        return true
    }
}
