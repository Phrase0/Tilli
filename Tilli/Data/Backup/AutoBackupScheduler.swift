//
//  AutoBackupScheduler.swift
//  Tilli
//
//  App 切到背景時的自動備份：開關打開、iCloud 可用、有新資料（最新的 updatedAt 或匯入時間）且距上次滿一小時，
//  才在背景 context 匯出整份資料寫進 iCloud（檔名 Tilli-<裝置>-auto-<時間>.tilli），這台的自動備份保留最近 7 份
//  （不動其他裝置的、也不動還原前備份）。寫完記下時間與檔名，發 `autoBackupDidFinish` 讓開著的備份頁更新。
//  全程在背景執行，不擋結帳；任何失敗都只略過，不拋錯。
//

import Foundation
import CoreData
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
    /// 匯入成功的時間（匯入的紀錄帶著舊的 updatedAt，要另外記）
    static let lastLocalDataChangeKey = "lastLocalDataChangeAt"

    static func lastBackupAt(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: lastBackupKey) as? Date
    }

    /// 匯入（覆蓋、單一場次覆蓋、合併）成功後呼叫，讓下次自動備份把匯入的資料備份起來
    static func recordLocalDataChange(at date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: lastLocalDataChangeKey)
    }

    static func lastLocalDataChangeAt(defaults: UserDefaults = .standard) -> Date? {
        defaults.object(forKey: lastLocalDataChangeKey) as? Date
    }

    /// 所有有 `updatedAt` 的 entity 裡最大的 `updatedAt`（資料與帳本都算）
    static func latestChangeAt(context: NSManagedObjectContext) -> Date? {
        guard let model = context.persistentStoreCoordinator?.managedObjectModel else { return nil }
        var latest: Date?
        for entity in model.entities where entity.attributesByName["updatedAt"] != nil {
            guard let name = entity.name else { continue }
            let request = NSFetchRequest<NSDictionary>(entityName: name)
            request.resultType = .dictionaryResultType
            let expression = NSExpressionDescription()
            expression.name = "maxUpdatedAt"
            expression.expression = NSExpression(forFunction: "max:",
                arguments: [NSExpression(forKeyPath: "updatedAt")])
            expression.expressionResultType = .dateAttributeType
            request.propertiesToFetch = [expression]
            if let date = (try? context.fetch(request))?.first?["maxUpdatedAt"] as? Date,
               latest == nil || date > latest! {
                latest = date
            }
        }
        return latest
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
        let lastLocalChange = lastLocalDataChangeAt(defaults: defaults)
        let appVersion = Bundle.main.appVersion
        let deviceName = DeviceName.current(defaults: defaults)

        let data: Data? = await context.perform {
            let latest = AutoBackupPolicy.latestChange(dataUpdatedAt: latestChangeAt(context: context),
                                                       localDataChangeAt: lastLocalChange)
            guard AutoBackupPolicy.shouldBackup(isEnabled: true, lastBackupAt: lastBackup,
                                                latestChangeAt: latest, now: now) else { return nil }
            do {
                let snapshot = try BackupExporter.snapshot(scope: .full, qrCodeIds: [], context: context,
                                                           deviceName: deviceName,
                                                           appVersion: appVersion, now: now)
                return try BackupCodec.encode(snapshot)
            } catch {
                return nil
            }
        }
        guard let data else { return false }

        let url: URL
        do {
            url = try store.write(data, kind: .auto, createdAt: now, deviceName: deviceName)
        } catch {
            return false
        }
        store.prune(keep: AutoBackupPolicy.keepCount, kind: .auto, deviceName: deviceName)
        defaults.set(now, forKey: lastBackupKey)
        defaults.set(url.lastPathComponent, forKey: lastBackupFileNameKey)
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
