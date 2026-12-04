//
//  QRCodeEditViewModel.swift
//  Tilli
//
//  新增或編輯一個收款碼：名稱、圖片、儲存。`code` 為 nil 表示新增。
//

import SwiftUI

class QRCodeEditViewModel: ObservableObject {

    let code: QRCodeModel?
    @Published var name: String
    @Published var selectedImage: UIImage?
    @Published var showingImagePicker = false

    private var repository: QRCodeRepository?

    init(code: QRCodeModel?) {
        self.code = code
        self.name = code?.name ?? ""
    }

    /// 由 View 的 onAppear 注入
    func updateDataManagers(qrCodeRepository: QRCodeRepository) {
        repository = qrCodeRepository
    }

    var hasImage: Bool { selectedImage != nil || code?.imageData != nil }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 要有圖片、名稱不能是空白（含全形空白）
    /// 別台來的收款碼不能改名稱和圖片，只能用、只能刪
    var isEditable: Bool { code?.isOwnedByThisDevice ?? true }

    var canSave: Bool { isEditable && hasImage && !trimmedName.isEmpty }

    /// 儲存：新增或改名、換圖。不符合 `canSave`（或還沒注入 repository）時不寫入並回傳 false
    @discardableResult
    func save() -> Bool {
        guard canSave, let repository else { return false }
        var model = code ?? QRCodeModel()
        if let selectedImage { model.imageData = ImageProcessor.processForLocal(selectedImage, type: .qrCode) }
        if code == nil {
            _ = repository.add(name: trimmedName, imageData: model.imageData)
        } else {
            model.name = trimmedName
            _ = repository.update(model)
        }
        return true
    }
}
