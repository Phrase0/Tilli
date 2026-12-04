//
//  QRCodeListViewModel.swift
//  Tilli
//
//  收款碼清單：排序、刪除。排在最上面的是新場次電子支付預設顯示的收款碼。
//

import SwiftUI

class QRCodeListViewModel: ObservableObject {

    @Published var pendingDelete: QRCodeModel?
    @Published var showingNewCode = false

    func move(from source: IndexSet, to destination: Int, repository: QRCodeRepository) {
        var ids = repository.qrCodes.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        _ = repository.reorder(ids)
    }

    func confirmDelete(repository: QRCodeRepository) {
        guard let code = pendingDelete else { return }
        _ = repository.delete(code.id)
        pendingDelete = nil
    }
}
