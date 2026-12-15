//
//  UserProfileModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/20.
//

import Foundation

/// 本機個人資料（名稱與頭貼），沒有帳號概念
struct UserProfileModel: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var imageData: Data? = nil       // 頭貼（已由 ImageProcessor 處理成 200×200pt（×螢幕倍率）JPEG）

    // MARK: - 姓名縮寫（顯示用）
    var nameInitials: String {
        return String(name.prefix(2))
    }
}
