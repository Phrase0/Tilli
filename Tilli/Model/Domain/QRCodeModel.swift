//
//  QRCodeModel.swift
//  Tilli
//
//  收款碼（電子支付用的收款 QR code 圖片＋名稱）。
//

import Foundation

struct QRCodeModel: Identifiable, Codable, Hashable {
    var id: UUID = UUID()
    var name: String = ""
    var imageData: Data?              // 已由 ImageProcessor 處理成 512×512pt（×螢幕倍率）PNG；刪除後為 nil
    var sortOrder: Int = 0
    var createdAt: Date = Date()
    var ownership = Ownership()      // 擁有者（建立它的那台）；寫入 CoreData 由 Repository／匯入處理
    var deletedAt: Date?              // 軟刪除時間（nil 表示未刪除）

    /// 別台來的收款碼只能用、只能刪
    var isOwnedByThisDevice: Bool { ownership.isOwnedByThisDevice }

    /// 不是這台的收款碼的標籤：「來自 X」
    var ownerLabel: String? {
        guard !isOwnedByThisDevice else { return nil }
        let name = ownership.deviceName ?? ""
        return String.localized("ownershipFrom \(name)")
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
