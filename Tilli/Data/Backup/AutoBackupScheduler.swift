//
//  AutoBackupScheduler.swift
//  Tilli
//
//  App 切到背景時的自動備份：開關打開、iCloud 可用、距上次滿一小時，且備份內容跟上次不同（比對雜湊，spec §7.1）
//  才在背景 context 匯出整份資料寫進 iCloud（檔名 Tilli-<裝置>-auto-<時間>.tilli），這台的自動備份保留最近 7 份
//  （不動其他裝置的、也不動還原前備份）。寫完記下時間、檔名、內容雜湊，發 `autoBackupDidFinish` 讓開著的備份頁更新。
//  全程在背景執行，不擋結帳；任何失敗都只略過，不拋錯。
//

import Foundation
import CoreData
import CryptoKit
import UIKit

extension Notification.Name {
    /// 自動備份寫完（在主執行緒發出）
    static let autoBackupDidFinish = Notification.Name("autoBackupDidFinish")
}

enum AutoBackupScheduler {
    static let lastBackupKey = "lastAutoBackupAt"
    static let lastBackupFileNameKey = "lastAutoBackupFileName"
    /// 上次還原前備份的檔名（匯入流程寫入）
    static let lastPreRestoreFileNameKey = "lastPreRestoreBackupFileName"
    /// 上次自動備份的內容雜湊（不含建立時間等 manifest 欄位）
    static let lastContentHashKey = "lastAutoBackupContentHash"

    static func lastBackupAt(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: lastBackupKey) as? Date
    }

    /// 快照內容的雜湊：manifest 換成固定值後編碼再算 SHA-256，同樣的資料得到同樣的值
    static func contentHash(of snapshot: BackupSnapshot) throws -> String {
        var normalized = snapshot
        normalized.manifest = BackupManifest(createdAt: Date(timeIntervalSince1970: 0))
        let data = try BackupCodec.encode(normalized)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 需要時備份一次。回傳是否真的寫了備份。
    /// `store` 傳 nil 時才解析 iCloud 容器（開關關閉時不會碰 iCloud）。
    @discardableResult
    static func runIfNeeded(now: Date = Date(),
                            container: NSPersistentContainer = PersistenceController.shared.container,
                            store: BackupStore? = nil,
                            defaults: UserDefaults = .standard) async -> Bool {
        guard AutoBackupSetting.isEnabled(defaults: defaults) else { return false }
        let store = await resolve(store)
        guard store.isAvailable else { return false }

        let context = container.newBackgroundContext()
        let lastBackup = lastBackupAt(defaults: defaults)
        guard AutoBackupPolicy.isDue(isEnabled: true, lastBackupAt: lastBackup, now: now) else { return false }
        let lastHash = defaults.string(forKey: lastContentHashKey)
        let appVersion = Bundle.main.appVersion
        let deviceName = DeviceName.current(defaults: defaults)

        let encoded: (data: Data, hash: String)? = await context.perform {
            do {
                let snapshot = try BackupExporter.snapshot(scope: .full, qrCodeIds: [], context: context,
                                                           deviceName: deviceName,
                                                           appVersion: appVersion, now: now)
                let hash = try contentHash(of: snapshot)
                guard AutoBackupPolicy.hasChanged(contentHash: hash, lastContentHash: lastHash) else { return nil }
                return (try BackupCodec.encode(snapshot), hash)
            } catch {
                return nil
            }
        }
        guard let (data, hash) = encoded else { return false }

        let url: URL
        do {
            url = try store.write(data, kind: .auto, createdAt: now, deviceName: deviceName)
        } catch {
            return false
        }
        store.prune(keep: AutoBackupPolicy.keepCount, kind: .auto, deviceName: deviceName)
        defaults.set(now, forKey: lastBackupKey)
        defaults.set(url.lastPathComponent, forKey: lastBackupFileNameKey)
        defaults.set(hash, forKey: lastContentHashKey)
        await MainActor.run {
            NotificationCenter.default.post(name: .autoBackupDidFinish, object: nil)
        }
        return true
    }

    private static func resolve(_ store: BackupStore?) async -> BackupStore {
        if let store { return store }
        return await BackupStore.iCloud()
    }

    /// App 進背景時呼叫：包在 beginBackgroundTask 內，系統回收時間前盡量寫完
    @MainActor
    static func runInBackgroundTask() {
        guard AutoBackupSetting.isEnabled() else { return }
        var taskId = UIBackgroundTaskIdentifier.invalid
        taskId = UIApplication.shared.beginBackgroundTask(withName: "AutoBackup") {
            UIApplication.shared.endBackgroundTask(taskId)
            taskId = .invalid
        }
        Task.detached(priority: .utility) {
            await runIfNeeded()
            await MainActor.run {
                if taskId != .invalid {
                    UIApplication.shared.endBackgroundTask(taskId)
                    taskId = .invalid
                }
            }
        }
    }
}
