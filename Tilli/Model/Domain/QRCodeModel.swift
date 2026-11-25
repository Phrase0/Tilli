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
    var ownership = Ownership()      // 擁有者（§9.3b）；寫入 CoreData 由 Repository／匯入處理
    var deletedAt: Date?              // 軟刪除時間（nil 表示未刪除）

    /// 別台來的收款碼只能用、只能刪（spec §9.3b）
    var isOwnedByThisDevice: Bool { ownership.isOwnedByThisDevice }

    /// 不是這台的收款碼的標籤：「來自 X」；換機交出去的是「已交給新手機」
    var ownerLabel: String? {
        guard !isOwnedByThisDevice else { return nil }
        guard let name = ownership.deviceName, !name.isEmpty else {
            return String.localized("ownershipHandedOver")
        }
        return String.localized("ownershipFrom \(name)")
    }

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
        self.ownership = entity.ownership
        self.deletedAt = entity.deletedAt
    }
}

// MARK: - 讀備份檔（舊檔沒有擁有者欄位）
extension QRCodeModel {
    private enum CodingKeys: String, CodingKey {
        case id, name, imageData, sortOrder, createdAt, deletedAt, ownership
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        imageData = try c.decodeIfPresent(Data.self, forKey: .imageData)
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date(timeIntervalSince1970: 0)
        deletedAt = try c.decodeIfPresent(Date.self, forKey: .deletedAt)
        ownership = try c.decodeIfPresent(Ownership.self, forKey: .ownership) ?? Ownership()
    }
}
