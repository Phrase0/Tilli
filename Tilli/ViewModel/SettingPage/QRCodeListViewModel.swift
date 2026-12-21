//
//  QRCodeListViewModel.swift
//  Tilli
//
//  收款碼清單：排序、刪除。排在最上面的是新場次電子支付預設顯示的收款碼。
//

import SwiftUI
import Combine

class QRCodeListViewModel: ObservableObject {

    /// 清單上的收款碼（排序後）
    @Published private(set) var qrCodes: [QRCodeModel] = []
    @Published var pendingDelete: QRCodeModel?
    @Published var showingNewCode = false

    private var repository: QRCodeRepository?
    /// 匯入寫入後（`localDataDidChange`）重新載入
    private var localDataObserver: AnyCancellable?

    init() {
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.load() }
    }

    /// 由 View 的 onAppear 注入
    func updateDataManagers(qrCodeRepository: QRCodeRepository) {
        repository = qrCodeRepository
    }

    /// 排序按鈕：兩個以上才能排
    var canReorder: Bool { qrCodes.count >= 2 }

    /// 從本機重新讀取清單
    func load() {
        guard let repository else { return }
        repository.load()
        qrCodes = repository.qrCodes
    }

    func move(from source: IndexSet, to destination: Int) {
        guard let repository else { return }
        var ids = qrCodes.map(\.id)
        ids.move(fromOffsets: source, toOffset: destination)
        _ = repository.reorder(ids)
        load()
    }

    func confirmDelete() {
        guard let repository, let code = pendingDelete else { return }
        _ = repository.delete(code.id)
        pendingDelete = nil
        load()
    }
}
