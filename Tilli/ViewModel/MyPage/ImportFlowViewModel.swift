//
//  ImportFlowViewModel.swift
//  Tilli
//
//  匯入 .tilli 檔的流程：
//  整個 App 的檔案只能覆蓋；單一場次檔可選覆蓋或合併。
//    覆蓋：確認視窗（列出這台不在檔案裡、覆蓋後會消失的資料）→ 寫入 → 結果
//    合併：直接寫入 → 結果（場次設定跟著擁有者，沒有確認清單）
//  整個 App 的備份只能還原到同一個 Apple ID 的手機（或這台自己匯出的），不行時直接顯示原因。
//  還沒設定收銀裝置名稱時先跳出填寫，沒填不能匯入。
//  寫入前先把目前資料備份一份（`PreRestoreBackup`），只存本機（「檔案」App › 我的 iPhone › Tilli）。
//  讀寫 CoreData 都經 `BackupImporter`／`BackupExporter`（Data 層），這裡不碰 context。
//

import Foundation

/// 匯入結果畫面的內容
struct ImportSummary: Equatable {
    let newTransactionCount: Int
    let newProductCount: Int
    let oversold: [OversoldItem]
    let priceMismatches: [PriceMismatch]
    var notices: [MergeNotice] = []
}

@MainActor
final class ImportFlowViewModel: ObservableObject {

    enum Step: Equatable {
        case chooseMode
        case finished(ImportSummary)
        case failed(BackupError)
    }

    /// 覆蓋前的確認視窗內容
    enum OverwriteConfirmation: Equatable {
        case full(LocalOnlyCounts)
        case event(title: String, localOnlyTransactionCount: Int)
    }

    @Published private(set) var step: Step
    /// 有值時顯示覆蓋確認視窗
    @Published var overwriteConfirmation: OverwriteConfirmation?
    /// 單一場次檔的場次在這台已永久刪除：選覆蓋或合併時先問要不要重新匯入
    @Published var showPurgedPrompt = false
    /// 永久刪除提示確認後要做的寫入
    private var pendingPurgedMode: Mode?
    /// 寫入中（還原前備份＋匯入）
    @Published private(set) var isWorking = false
    @Published private(set) var isCancelled = false
    /// 匯入前要先填收銀裝置名稱
    @Published var showDeviceNamePrompt = false
    /// 收銀裝置名稱填好了（沒填不能匯入）
    @Published private(set) var hasDeviceName: Bool

    /// 檔案內容；讀不懂時為 nil（step 為 .failed）
    let snapshot: BackupSnapshot?

    private let importer: BackupImporter
    /// 寫入前的還原前備份（本機 Documents/）
    private let preRestoreBackup: PreRestoreBackup
    /// 正在匯入的檔名：清理還原前備份時不刪它
    private let sourceFileName: String?
    private let defaults: UserDefaults
    private let now: () -> Date

    /// `decoded` 由呼叫端在背景解碼好（`ImportFileRequest.decoding`）
    init(decoded: Result<BackupSnapshot, BackupError>,
         sourceFileName: String? = nil,
         importer: BackupImporter = BackupImporter(),
         preRestoreStore: BackupStore = .local(),
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.importer = importer
        self.preRestoreBackup = PreRestoreBackup(exporter: BackupExporter(context: importer.context),
                                                 store: preRestoreStore, defaults: defaults)
        self.sourceFileName = sourceFileName
        self.defaults = defaults
        self.now = now
        let hasDeviceName = DeviceName.isCustomized(defaults: defaults)
        self.hasDeviceName = hasDeviceName
        switch decoded {
        case .success(let s):
            snapshot = s
            let check = s.manifest.scope == .full ? BackupImporter.restoreCheck(s, defaults: defaults) : .allowed
            if check == .allowed {
                step = .chooseMode
                showDeviceNamePrompt = !hasDeviceName
            } else {
                step = .failed(.restoreNotAllowed(check))
            }
        case .failure(let error):
            snapshot = nil
            step = .failed(error)
        }
    }

    // MARK: - 檔案資訊

    var scope: BackupScope? { snapshot?.manifest.scope }

    /// 單一場次檔的場次名稱；整個 App 的備份為 nil
    var eventTitle: String? {
        guard let snapshot, case .event(let id) = snapshot.manifest.scope else { return nil }
        return snapshot.events.first { $0.id == id }?.title
    }

    /// 檔案裡未刪除的場次數
    var fileEventCount: Int { snapshot?.events.filter { $0.deletedAt == nil }.count ?? 0 }

    /// 檔案裡的交易筆數
    var fileTransactionCount: Int { snapshot?.transactions.count ?? 0 }

    /// 來源裝置名稱
    var fileDeviceName: String { snapshot?.manifest.deviceName ?? "" }

    /// 檔案建立時間（顯示用）
    var fileCreatedAtText: String {
        snapshot.map { DateFormatter.dateTime.string(from: $0.manifest.createdAt) } ?? ""
    }

    /// 「覆蓋」按鈕下的說明
    var overwriteHint: String {
        if let title = eventTitle {
            // 只把這台的「%@」換成檔案裡的版本，其他場次不動。
            return String.localized("importOverwriteHintEvent \(title)")
        }
        // 這台的資料全部換成備份的內容。
        return String.localized("importOverwriteHintFull")
    }

    /// 整個 App 的檔案只能覆蓋；合併只用單一場次檔
    var allowsMerge: Bool {
        guard let snapshot, case .event = snapshot.manifest.scope else { return false }
        return true
    }

    /// 名稱填好：關掉填寫視窗、重新讀取名稱（畫面會顯示「收銀裝置：<名稱>」，可以匯入）
    func deviceNameSaved() {
        hasDeviceName = DeviceName.isCustomized(defaults: defaults)
        showDeviceNamePrompt = false
    }

    // MARK: - 覆蓋

    func requestOverwrite() {
        guard let snapshot, hasDeviceName else { return }
        if askReimportIfPurged(.overwrite) { return }
        switch snapshot.manifest.scope {
        case .full:
            overwriteConfirmation = .full(importer.localOnlyCounts(comparedWith: snapshot))
        case .event(let id):
            let count = importer.localOnlyTransactionCount(eventId: id, comparedWith: snapshot)
            overwriteConfirmation = .event(title: eventTitle ?? "", localOnlyTransactionCount: count)
        }
    }

    /// 覆蓋確認視窗的內文；單一場次且這台有檔案裡沒有的交易時多一行筆數
    var overwriteMessage: String? {
        switch overwriteConfirmation {
        case nil:
            return nil
        case .full(let counts):
            // 這台的所有場次、商品、交易、收款碼和個人資料都會換成備份的內容。
            let message = String.localized("importOverwriteConfirmFull")
            guard counts.eventCount > 0 || counts.transactionCount > 0 else { return message }
            // 這台有 %1$lld 個場次、%2$lld 筆交易不在檔案裡，覆蓋後會消失。
            return message + "\n" + String.localized("importOverwriteLocalOnlyFull \(counts.eventCount) \(counts.transactionCount)")
        case let .event(title, count):
            // 這台的『%@』會換成檔案裡的版本。
            let message = String.localized("importOverwriteConfirmEvent \(title)")
            guard count > 0 else { return message }
            // 這台有 %lld 筆交易不在檔案裡，覆蓋後會消失。
            return message + "\n" + String.localized("importOverwriteLocalOnly \(count)")
        }
    }

    func confirmOverwrite() async {
        overwriteConfirmation = nil
        await write(.overwrite)
    }

    // MARK: - 合併

    /// 合併單一場次檔：沒有確認清單，直接寫入
    func chooseMerge() async {
        guard allowsMerge else { return }
        if askReimportIfPurged(.merge) { return }
        await write(.merge)
    }

    // MARK: - 已永久刪除的場次

    /// 單一場次檔的場次在這台已永久刪除：記下要做的寫入、顯示提示，回傳 true（先不寫）
    private func askReimportIfPurged(_ mode: Mode) -> Bool {
        guard let snapshot, case .event(let id) = snapshot.manifest.scope, importer.isPurged(eventId: id) else { return false }
        pendingPurgedMode = mode
        showPurgedPrompt = true
        return true
    }

    /// 「重新匯入」：拿掉刪除紀錄，只用檔案內容重建（覆蓋或合併都一樣，不再跳覆蓋確認）
    func confirmReimport() async {
        showPurgedPrompt = false
        guard let mode = pendingPurgedMode else { return }
        pendingPurgedMode = nil
        await write(mode, reimportPurged: true)
    }

    /// 「不要」：略過這個場次，什麼都不寫（下次匯入同一個檔案仍會再問）
    func declineReimport() {
        showPurgedPrompt = false
        pendingPurgedMode = nil
        cancel()
    }

    /// 取消：什麼都不寫
    func cancel() {
        overwriteConfirmation = nil
        isCancelled = true
    }

    // MARK: - 寫入

    private enum Mode { case overwrite, merge }

    private func write(_ mode: Mode, reimportPurged: Bool = false) async {
        guard let snapshot, !isCancelled, !isWorking, hasDeviceName else { return }
        isWorking = true
        defer { isWorking = false }
        await Task.waitForNextFrame()
        let date = now()

        guard await preRestoreBackup.write(at: date, protecting: sourceFileName) else {
            step = .failed(.writeFailed)
            return
        }

        do {
            switch mode {
            case .overwrite:
                step = .finished(try overwrite(snapshot, reimportPurged: reimportPurged, now: date))
            case .merge:
                guard case .event(let eventId) = snapshot.manifest.scope else { return }
                let report = try importer.mergeEvent(with: snapshot, eventId: eventId,
                                                     incomingQRCodeIds: snapshot.qrCodes.map(\.id),
                                                     reimportPurged: reimportPurged, now: date, defaults: defaults)
                step = .finished(ImportSummary(newTransactionCount: report.newTransactionCount,
                                               newProductCount: report.newProductCount,
                                               oversold: report.oversold,
                                               priceMismatches: report.priceMismatches,
                                               notices: report.notices))
            }
        } catch let error as BackupError {
            step = .failed(error)
        } catch {
            step = .failed(.writeFailed)
        }
    }

    /// 覆蓋；結果的「新增」= 檔案裡有、這台原本沒有的交易與（未刪除的）商品
    private func overwrite(_ s: BackupSnapshot, reimportPurged: Bool, now date: Date) throws -> ImportSummary {
        let existingTransactionIds = importer.existingTransactionIds()
        let existingProductIds = importer.existingProductIds()
        var transactions = s.transactions
        var products = s.products.filter { $0.deletedAt == nil }

        switch s.manifest.scope {
        case .full:
            try importer.overwrite(with: s, now: date, defaults: defaults)
        case .event(let id):
            try importer.overwriteEvent(with: s, eventId: id, incomingQRCodeIds: s.qrCodes.map(\.id),
                                        reimportPurged: reimportPurged, now: date, defaults: defaults)
            transactions = transactions.filter { $0.eventId == id }
            products = products.filter { $0.eventId == id }
        }
        return ImportSummary(
            newTransactionCount: transactions.filter { !existingTransactionIds.contains($0.id) }.count,
            newProductCount: products.filter { !existingProductIds.contains($0.id) }.count,
            oversold: [], priceMismatches: [])
    }

    // MARK: - 結果文字

    /// 合併結果的提示文字
    var noticeRows: [String] {
        guard case .finished(let summary) = step else { return [] }
        return summary.notices.map(Self.noticeText)
    }

    static func noticeText(_ notice: MergeNotice) -> String {
        switch notice {
        case .mergedIntoDeletedEvent(let eventName):
            // 「%@」在這台已刪除，交易已併入，可到「最近刪除」復原後查看。
            return String.localized("importNoticeDeletedEvent \(eventName)")
        }
    }

    /// 「價格跟目前不同」每一列的文字
    var priceRows: [String] {
        guard case .finished(let summary) = step else { return [] }
        return summary.priceMismatches.map(Self.priceRowText)
    }

    /// 「南港・抹茶大福　以 NT$60 賣出 3 件（目前 NT$70，差 NT$30）」；金額依場次幣別，差額為負時寫「多收」
    static func priceRowText(_ item: PriceMismatch) -> String {
        func money(_ value: Decimal) -> String { MoneyHelper.format(value, currency: item.currency) }
        let sold = money(item.soldPrice)
        let current = money(item.currentPrice)
        if item.difference < 0 {
            let over = money(MoneyHelper.subtract(0, item.difference))
            // %1$@・%2$@　以 %3$@ 賣出 %4$lld 件（目前 %5$@，多收 %6$@）
            return String.localized("importPriceRowOver \(item.eventName) \(item.productName) \(sold) \(item.quantity) \(current) \(over)")
        }
        // %1$@・%2$@　以 %3$@ 賣出 %4$lld 件（目前 %5$@，差 %6$@）
        return String.localized("importPriceRowUnder \(item.eventName) \(item.productName) \(sold) \(item.quantity) \(current) \(money(item.difference))")
    }

    /// 無法匯入的說明
    static func failureMessage(_ error: BackupError) -> String {
        switch error {
        case .unreadable:
            // 檔案無法讀取
            return String.localized("importErrorUnreadable")
        case .newerFormat:
            // 請更新 App 後再匯入
            return String.localized("importErrorNewerFormat")
        case .eventNotInFile:
            // 檔案裡找不到這個場次，沒有匯入任何資料
            return String.localized("importErrorEventNotInFile")
        case .writeFailed:
            // 匯入失敗，資料沒有變更
            return String.localized("importErrorWriteFailed")
        case .eventPurged:
            // 這個場次已永久刪除
            return String.localized("importPurgedTitle")
        case .restoreNotAllowed(let check):
            switch check {
            case .differentAccount:
                // 這份備份屬於別的 Apple ID，只能還原到同一個 Apple ID 的手機。要給幫手請用場次的「匯出這個場次」。
                return String.localized("importErrorOtherAppleID")
            case .thisDeviceUnverified:
                // 請登入同一個 Apple ID、開啟 iCloud 雲碟並連上網路後再試一次。
                return String.localized("importErrorICloudUnavailable")
            case .sourceHasNoAccount, .allowed:
                // 這份備份無法還原到這台手機。
                return String.localized("importErrorNoAccount")
            }
        }
    }
}
