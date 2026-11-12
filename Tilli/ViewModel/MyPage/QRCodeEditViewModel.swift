//
//  QRCodeEditViewModel.swift
//  Tilli
//
//  新增或編輯一個付款碼：名稱、圖片、儲存、設為這台預設。`code` 為 nil 表示新增。
//

import SwiftUI

class QRCodeEditViewModel: ObservableObject {

    let code: QRCodeModel?
    @Published var name: String
    @Published var selectedImage: UIImage?
    @Published var showingImagePicker = false
    @Published private(set) var isDefault = false

    private let defaults: UserDefaults

    init(code: QRCodeModel?, defaults: UserDefaults = .standard) {
        self.code = code
        self.name = code?.name ?? ""
        self.defaults = defaults
    }

    var hasImage: Bool { selectedImage != nil || code?.imageData != nil }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 要有圖片、名稱不能是空白（含全形空白）
    var canSave: Bool { hasImage && !trimmedName.isEmpty }

    /// 儲存：新增或改名、換圖。不符合 `canSave` 時不寫入並回傳 false
    @discardableResult
    func save(repository: QRCodeRepository) -> Bool {
        guard canSave else { return false }
        var model = code ?? QRCodeModel()
        if let selectedImage { model.image = selectedImage }
        if code == nil {
            repository.add(name: trimmedName, imageData: model.imageData)
        } else {
            model.name = trimmedName
            repository.update(model)
        }
        return true
    }

    /// 重新計算「是否為這台實際生效的預設」（預設已刪除時，生效的是排序第一個）
    func refreshIsDefault(in codes: [QRCodeModel]) {
        guard let code else { isDefault = false; return }
        let defaultId = PaymentQRCodePreference.defaultId(defaults: defaults)
        let effective = codes.first { $0.id == defaultId } ?? codes.first
        isDefault = effective?.id == code.id
    }

    func setDefault(in codes: [QRCodeModel]) {
        guard let code else { return }
        PaymentQRCodePreference.setDefault(code.id, defaults: defaults)
        refreshIsDefault(in: codes)
    }
}
