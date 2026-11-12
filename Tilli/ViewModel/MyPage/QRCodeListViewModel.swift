//
//  QRCodeListViewModel.swift
//  Tilli
//
//  付款碼清單與編輯頁共用：排序、刪除、設為預設（這台）、新增／儲存。
//

import SwiftUI

class QRCodeListViewModel: ObservableObject {

    /// 這台的預設付款碼 id（`PaymentQRCodePreference`，存 UserDefaults）
    @Published private(set) var defaultId: UUID?
    @Published var pendingDelete: QRCodeModel?
    @Published var showingNewCode = false

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        refreshDefault()
    }

    func refreshDefault() {
        defaultId = PaymentQRCodePreference.defaultId(defaults: defaults)
    }

    func isDefault(_ code: QRCodeModel, in codes: [QRCodeModel]) -> Bool {
        // 預設已刪除時，實際生效的是排序第一個
        let effective = codes.first { $0.id == defaultId } ?? codes.first
        return effective?.id == code.id
    }

    func setDefault(_ code: QRCodeModel) {
        PaymentQRCodePreference.setDefault(code.id, defaults: defaults)
        refreshDefault()
    }

    func move(from source: IndexSet, to destination: Int, repository: QRCodeRepository) {
        var ids = repository.qrCodes.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        repository.reorder(ids)
    }

    func confirmDelete(repository: QRCodeRepository) {
        guard let code = pendingDelete else { return }
        repository.delete(code.id)
        pendingDelete = nil
    }

    /// 儲存付款碼：`existing` 為 nil 時新增，否則改名、換圖
    func save(existing: QRCodeModel?, name: String, image: UIImage?, repository: QRCodeRepository) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var model = existing ?? QRCodeModel()
        if let image { model.image = image }
        if existing == nil {
            repository.add(name: trimmed, imageData: model.imageData)
        } else {
            model.name = trimmed
            repository.update(model)
        }
    }
}
