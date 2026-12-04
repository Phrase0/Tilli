//
//  UserRepository.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/20.
//

import Foundation
import CoreData
import os

/// 本機個人資料的讀寫（整個 App 只有一筆）。由 `TilliApp` 建立一份放進環境，「我的」頁注入 ViewModel
class UserRepository: ObservableObject {

    private let context: NSManagedObjectContext
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tilli", category: "UserRepository")

    init(container: NSPersistentContainer = PersistenceController.shared.container) {
        self.context = container.viewContext
    }

    /// 讀取本機個人資料；從未儲存過回傳 nil
    func loadProfile() -> UserProfileModel? {
        let request: NSFetchRequest<CDUserProfileEntity> = CDUserProfileEntity.fetchRequest()
        request.fetchLimit = 1

        do {
            return try context.fetch(request).first?.toModel()
        } catch {
            logger.error("loadProfile failed: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    /// 寫入個人資料；已有資料就更新同一筆，沒有就新增。查詢或存檔失敗時撤回並回傳 false
    func saveProfile(_ profile: UserProfileModel) -> Bool {
        let request: NSFetchRequest<CDUserProfileEntity> = CDUserProfileEntity.fetchRequest()
        request.fetchLimit = 1

        do {
            if let entity = try context.fetch(request).first {
                entity.update(from: profile)
            } else {
                _ = CDUserProfileEntity.make(from: profile, in: context)
            }
        } catch {
            logger.error("saveProfile fetch failed: \(String(describing: error), privacy: .public)")
            return false
        }
        return context.saveOrRollback("UserRepository.saveProfile")
    }
}
