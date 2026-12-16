//
//  EPaymentViewModel.swift
//  Tilli
//
//  Created by Peiyun on 2025/10/9.
//

import Foundation
import SwiftUI
import Combine

class EPaymentViewModel: ObservableObject {

    let event: EventModel
    /// 進付款頁當下的定價快照（含補記帳日期）
    let snapshot: PaymentSnapshot

    /// 日期不在場次期間、結帳失敗兩個提示框
    @Published var alerts = CheckoutAlerts()
    /// 目前顯示的收款碼 id；進頁面時由 `PaymentQRCodePreference.resolve` 決定
    @Published var selectedQRCodeId: UUID?
    /// 可選的收款碼（排序後）
    @Published private(set) var qrCodes: [QRCodeModel] = []

    private var qrCodeRepository: QRCodeRepository?
    /// 注入前沒有寫入點，送出一律失敗
    private var submitter: CheckoutSubmitter
    /// 匯入寫入後（`localDataDidChange`）重新讀取收款碼，選取不變
    private var localDataObserver: AnyCancellable?

    /// 「現在」的基準，測試時注入
    var now: () -> Date = Date.init

    var totalAmount: Decimal { snapshot.total }

    init(event: EventModel, snapshot: PaymentSnapshot) {
        self.event = event
        self.snapshot = snapshot
        self.submitter = CheckoutSubmitter(event: event, ledgerWriter: nil, productRepository: nil, access: .denied)
        localDataObserver = NotificationCenter.default.publisher(for: .localDataDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadQRCodes() }
    }

    /// 進頁面時：重新讀取收款碼，選出預設收款碼（場次上次用的 → 這台預設 → 排序第一個）
    func loadQRCodes(defaults: UserDefaults = .standard) {
        reloadQRCodes()
        selectedQRCodeId = PaymentQRCodePreference.resolve(codes: qrCodes, eventId: event.id, defaults: defaults)?.id
    }

    private func reloadQRCodes() {
        guard let qrCodeRepository else { return }
        qrCodeRepository.load()
        qrCodes = qrCodeRepository.qrCodes
    }

    /// 收款碼 2 個以上才顯示切換列
    var showsQRCodePicker: Bool { qrCodes.count >= 2 }

    /// 目前選中的收款碼；選中的已不在清單裡就退回排序第一個
    var selectedQRCode: QRCodeModel? {
        qrCodes.first { $0.id == selectedQRCodeId } ?? qrCodes.first
    }

    /// 目前收款碼的圖片；沒有圖或解不開時為 nil（不能完成付款）
    var selectedQRImage: UIImage? {
        selectedQRCode?.imageData.flatMap(UIImage.init(data:))
    }

    /// 由 View 的 onAppear 注入結帳寫入點、庫存來源、收款碼來源與會員權限
    func updateDataManagers(ledgerWriter: LedgerWriter, productRepository: ProductRepository, qrCodeRepository: QRCodeRepository,
                            access: FeatureAccess) {
        submitter = CheckoutSubmitter(event: event, ledgerWriter: ledgerWriter, productRepository: productRepository,
                                      access: access)
        self.qrCodeRepository = qrCodeRepository
    }

    /// 結帳寫入（`CheckoutSubmitter`）：交易、銷售扣庫存異動、商品庫存一次存檔，收款碼快照進交易。
    /// 日期不在場次期間或寫入失敗時什麼都沒寫入，設定對應的提示框並回傳 false，畫面留在付款頁；
    /// 成功才記下這個場次上次用的收款碼。
    func performCheckout(paymentQRCode: QRCodeModel?, defaults: UserDefaults = .standard) -> Bool {
        let outcome = submitter.submit(snapshot: snapshot, method: .ePayment, qrCode: paymentQRCode, now: now())
        guard alerts.apply(outcome, event: event) else { return false }
        if let paymentQRCode {
            PaymentQRCodePreference.setLastUsed(paymentQRCode.id, eventId: event.id, defaults: defaults)
        }
        return true
    }
}
