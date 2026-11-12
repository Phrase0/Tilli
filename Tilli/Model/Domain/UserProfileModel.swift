//
//  UserProfileModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/1/20.
//

import SwiftUI

/// 本機個人資料（名稱與頭貼），沒有帳號概念
struct UserProfileModel: Identifiable, Codable, Equatable {
    let id: UUID
    var name: String
    var imageData: Data? = nil
    let createdAt: Date
    var updatedAt: Date

    /// 本機頭貼。設值時只在這裡處理一次圖片（裁切、壓縮），呼叫端直接傳原圖。
    var image: UIImage? {
        get {
            guard let data = imageData else { return nil }
            return UIImage(data: data)
        }
        set {
            guard let newImage = newValue else {
                imageData = nil
                return
            }
            imageData = ImageProcessor.processForLocal(newImage, type: .thumbnail)
        }
    }

    // MARK: - 姓名縮寫（顯示用）
    var nameInitials: String {
        return String(name.prefix(2))
    }
}
