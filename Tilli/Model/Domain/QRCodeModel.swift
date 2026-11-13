//
//  QRCodeModel.swift
//  Tilli
//
//  收款碼（電子支付用的收款 QR code 圖片＋名稱）。
//

import SwiftUI

struct QRCodeModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var imageData: Data?              // 本地圖片資料；刪除後為 nil
    var sortOrder: Int = 0
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var deletedAt: Date?              // 軟刪除時間（nil 表示未刪除）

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
            // 512x512 PNG 無損
            imageData = ImageProcessor.processForLocal(newImage, type: .qrCode)
        }
    }
}

// MARK: - CoreData 轉換
extension QRCodeModel {
    init(entity: CDQRCodeEntity) {
        self.id = entity.id
        self.name = entity.name
        self.imageData = entity.imageData
        self.sortOrder = Int(entity.sortOrder)
        self.createdAt = entity.createdAt
        self.updatedAt = entity.updatedAt ?? entity.createdAt
        self.deletedAt = entity.deletedAt
    }
}
