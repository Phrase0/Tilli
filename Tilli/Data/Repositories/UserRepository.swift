//
//  UserRepository.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/20.
//

import Foundation
import CoreData

/// 本機個人資料的讀寫（整個 App 只有一筆）
class UserRepository {

    private let context: NSManagedObjectContext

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
            print("❌ loadProfile 失敗: \(error)")
            return nil
        }
    }

    /// 寫入個人資料；已有資料就更新同一筆，沒有就新增
    func saveProfile(_ profile: UserProfileModel) {
        let request: NSFetchRequest<CDUserProfileEntity> = CDUserProfileEntity.fetchRequest()
        request.fetchLimit = 1

        do {
            if let entity = try context.fetch(request).first {
                entity.update(from: profile)
            } else {
                _ = CDUserProfileEntity.make(from: profile, in: context)
            }
            try context.save()
        } catch {
            print("❌ saveProfile 失敗: \(error)")
        }
    }
}
