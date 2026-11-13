//
//  QRCodeListViewModel.swift
//  Tilli
//
//  收款碼清單：排序、刪除、哪一個是這台的預設。
//

import SwiftUI

class QRCodeListViewModel: ObservableObject {

    /// 這台的預設收款碼 id（`PaymentQRCodePreference`，存 UserDefaults）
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
        PaymentQRCodePreference.effectiveDefaultId(codes: codes, defaults: defaults) == code.id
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
}
