//
//  ImportFlowViewModel.swift
//  Tilli
//
//  匯入 .tilli 檔的流程（spec §7.3、§9.3、§9.3b、§9.5）：
//  選覆蓋或合併 →
//    覆蓋：確認視窗（整個 App／單一場次，單一場次列出這台不在檔案裡的交易筆數）→ 寫入 → 結果
//    合併：刪除確認清單 → 復原清單（沒有要問的就跳過）→ 寫入 → 結果
//  兩份清單都在寫入前決定；取消就什麼都不寫。
//  寫入前先把目前資料備份一份：一律存本機，自動備份開關打開時也存 iCloud。
//

import Foundation
import CoreData

/// 還原前備份要寫的位置
struct BackupStores {
    let local: BackupStore
    /// 只有自動備份開關打開時才會解析（可能很慢）
    let iCloud: () async -> BackupStore

    static var live: BackupStores {
        BackupStores(local: .local(), iCloud: { await BackupStore.iCloud() })
    }
}

/// 匯入結果畫面的內容
struct ImportSummary: Equatable {
    let newTransactionCount: Int
    let newProductCount: Int
    let oversold: [OversoldItem]
    let priceMismatches: [PriceMismatch]
}

/// 刪除確認清單的一組（場次；收款碼為 `eventName == nil`，放最後）
struct DeletionGroup: Identifiable {
    let id: String
    let eventName: String?
    let items: [DeletionCandidate]
}

@MainActor
final class ImportFlowViewModel: ObservableObject {

    enum Step: Equatable {
        case chooseMode
        case confirmDeletions
        case confirmRestores
        case finished(ImportSummary)
        case failed(BackupError)
    }

    /// 覆蓋前的確認視窗內容
    enum OverwriteConfirmation: Equatable {
        case full
        case event(title: String, localOnlyTransactionCount: Int)
    }

    @Published private(set) var step: Step
    /// 有值時顯示覆蓋確認視窗
    @Published var overwriteConfirmation: OverwriteConfirmation?
    /// 寫入中（還原前備份＋匯入）
    @Published private(set) var isWorking = false
    @Published private(set) var isCancelled = false

    @Published private(set) var deletionGroups: [DeletionGroup] = []
    @Published private(set) var blocked: [BlockedDeletion] = []
    @Published private(set) var restores: [RestoreCandidate] = []
    @Published var selectedDeletions: Set<MergeItemRef> = []
    @Published var selectedRestores: Set<UUID> = []

    /// 檔案內容；讀不懂時為 nil（step 為 .failed）
    let snapshot: BackupSnapshot?

    private let context: NSManagedObjectContext
    private let backupStores: BackupStores
    /// 正在匯入的檔名：清理還原前備份時不刪它
    private let sourceFileName: String?
    private let defaults: UserDefaults
    private let now: () -> Date

    private var proposal: MergeProposal?
    private var localSnapshot: BackupSnapshot?

    /// `decoded` 由呼叫端在背景解碼好（`ImportFileRequest.decoding`）
    init(decoded: Result<BackupSnapshot, BackupError>,
         sourceFileName: String? = nil,
         context: NSManagedObjectContext = PersistenceController.shared.container.viewContext,
         backupStores: BackupStores = .live,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.context = context
        self.backupStores = backupStores
        self.sourceFileName = sourceFileName
        self.defaults = defaults
        self.now = now
        switch decoded {
        case .success(let s):
            snapshot = s
            step = .chooseMode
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

    /// 這台還沒設定收銀裝置名稱：匯入別台的資料後兩台交易分不出來，提醒去設定（spec §4）
    var shouldPromptDeviceName: Bool {
        !DeviceName.isCustomized(defaults: defaults)
    }

    // MARK: - 覆蓋

    func requestOverwrite() {
        guard let snapshot else { return }
        switch snapshot.manifest.scope {
        case .full:
            overwriteConfirmation = .full
        case .event(let id):
            let count = BackupImporter.localOnlyTransactionCount(eventId: id, comparedWith: snapshot,
                                                                 context: context)
            overwriteConfirmation = .event(title: eventTitle ?? "", localOnlyTransactionCount: count)
        }
    }

    /// 覆蓋確認視窗的內文；單一場次且這台有檔案裡沒有的交易時多一行筆數
    var overwriteMessage: String? {
        switch overwriteConfirmation {
        case nil:
            return nil
        case .full:
            // 這台的所有場次、商品、交易、收款碼和個人資料都會換成備份的內容。
            return String.localized("importOverwriteConfirmFull")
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

    /// 算出合併提案；有要問的就進清單，沒有就直接寫入
    func chooseMerge() async {
        guard let snapshot, !isWorking else { return }
        isWorking = true
        await Task.waitForNextFrame()
        let local: BackupSnapshot
        do {
            local = try BackupExporter.snapshot(scope: .full, context: context,
                                                deviceName: DeviceName.current(defaults: defaults),
                                                appVersion: Bundle.main.appVersion, now: now())
        } catch {
            isWorking = false
            step = .failed(.writeFailed)
            return
        }
        // 比對是純函式，離開主執行緒算
        let p = await Task.detached(priority: .userInitiated) {
            BackupMerger.propose(local: local, incoming: snapshot)
        }.value
        isWorking = false
        localSnapshot = local
        proposal = p
        deletionGroups = Self.group(p.deletions)
        blocked = p.blocked
        restores = p.restores
        let decision = BackupMerger.defaultDecision(for: p)
        selectedDeletions = decision.delete
        selectedRestores = decision.restoreEventIds

        if !p.deletions.isEmpty || !p.blocked.isEmpty {
            step = .confirmDeletions
        } else {
            await advanceFromDeletions()
        }
    }

    func toggleDeletion(_ ref: MergeItemRef) {
        if selectedDeletions.contains(ref) { selectedDeletions.remove(ref) } else { selectedDeletions.insert(ref) }
    }

    func toggleRestore(_ id: UUID) {
        if selectedRestores.contains(id) { selectedRestores.remove(id) } else { selectedRestores.insert(id) }
    }

    /// 「全部保留」
    func keepAllDeletions() async {
        selectedDeletions = []
        await advanceFromDeletions()
    }

    /// 「刪除勾選的 (n)」
    func deleteSelected() async {
        await advanceFromDeletions()
    }

    /// 「復原勾選的 (n)」
    func restoreSelected() async {
        await write(.merge)
    }

    /// 「都不用」
    func restoreNone() async {
        selectedRestores = []
        await write(.merge)
    }

    private func advanceFromDeletions() async {
        if !restores.isEmpty {
            step = .confirmRestores
        } else {
            await write(.merge)
        }
    }

    /// 取消：什麼都不寫
    func cancel() {
        overwriteConfirmation = nil
        isCancelled = true
    }

    // MARK: - 寫入

    private enum Mode { case overwrite, merge }

    private func write(_ mode: Mode) async {
        guard let snapshot, !isCancelled, !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        await Task.waitForNextFrame()
        let date = now()

        guard await writePreRestoreBackup(at: date) else {
            step = .failed(.writeFailed)
            return
        }

        do {
            switch mode {
            case .overwrite:
                step = .finished(try overwrite(snapshot, now: date))
            case .merge:
                guard let proposal, let localSnapshot else { return }
                let decision = MergeDecision(delete: selectedDeletions, restoreEventIds: selectedRestores)
                let result = BackupMerger.resolve(proposal, local: localSnapshot, decision: decision, now: date)
                let report = try BackupImporter.applyMerge(result, incomingScope: snapshot.manifest.scope,
                                                           incomingQRCodeIds: snapshot.qrCodes.map(\.id),
                                                           context: context, now: date, defaults: defaults)
                step = .finished(ImportSummary(newTransactionCount: proposal.newTransactionCount,
                                               newProductCount: proposal.newProductCount,
                                               oversold: report.oversold,
                                               priceMismatches: report.priceMismatches))
            }
        } catch let error as BackupError {
            step = .failed(error)
        } catch {
            step = .failed(.writeFailed)
        }
    }

    /// 覆蓋；結果的「新增」= 檔案裡有、這台原本沒有的交易與（未刪除的）商品
    private func overwrite(_ s: BackupSnapshot, now date: Date) throws -> ImportSummary {
        let existingTransactionIds = Set(fetchIds(CDTransactionEntity.self))
        let existingProductIds = Set(fetchIds(CDProductEntity.self))
        var transactions = s.transactions
        var products = s.products.filter { $0.deletedAt == nil }

        switch s.manifest.scope {
        case .full:
            try BackupImporter.overwrite(with: s, context: context, now: date, defaults: defaults)
        case .event(let id):
            try BackupImporter.overwriteEvent(with: s, eventId: id, incomingQRCodeIds: s.qrCodes.map(\.id),
                                              context: context, now: date, defaults: defaults)
            transactions = transactions.filter { $0.eventId == id }
            products = products.filter { $0.eventId == id }
        }
        return ImportSummary(
            newTransactionCount: transactions.filter { !existingTransactionIds.contains($0.id) }.count,
            newProductCount: products.filter { !existingProductIds.contains($0.id) }.count,
            oversold: [], priceMismatches: [])
    }

    /// 還原前備份（檔名 Tilli-<裝置>-before-restore-<時間>.tilli）：一律寫本機 Documents/；
    /// 自動備份開關打開且 iCloud 可用時也寫 iCloud（失敗不擋）。各保留 7 份，不刪正在匯入的檔；
    /// iCloud 只清這台的舊檔（可能有同一個 Apple ID 其他裝置的備份）。寫好記下本機的檔名給備份頁顯示。
    /// 本機寫不進去就不匯入。讀資料在主執行緒（viewContext），編碼與寫檔在背景。
    private func writePreRestoreBackup(at date: Date) async -> Bool {
        let current: BackupSnapshot
        let deviceName = DeviceName.current(defaults: defaults)
        do {
            current = try BackupExporter.snapshot(scope: .full, context: context,
                                                  deviceName: deviceName,
                                                  appVersion: Bundle.main.appVersion, now: date)
        } catch {
            return false
        }
        let local = backupStores.local
        let iCloud: BackupStore? = AutoBackupSetting.isEnabled(defaults: defaults)
            ? await backupStores.iCloud() : nil
        let protecting = sourceFileName
        let written: String? = await Task.detached(priority: .userInitiated) {
            let data: Data
            let url: URL
            do {
                data = try BackupCodec.encode(current)
                url = try local.write(data, kind: .beforeRestore, createdAt: date, deviceName: deviceName)
            } catch {
                return nil
            }
            local.prune(keep: AutoBackupPolicy.keepCount, kind: .beforeRestore, protecting: protecting)
            if let iCloud, iCloud.isAvailable,
               (try? iCloud.write(data, kind: .beforeRestore, createdAt: date, deviceName: deviceName)) != nil {
                iCloud.prune(keep: AutoBackupPolicy.keepCount, kind: .beforeRestore,
                             deviceName: deviceName, protecting: protecting)
            }
            return url.lastPathComponent
        }.value
        guard let written else { return false }
        defaults.set(written, forKey: AutoBackupScheduler.lastPreRestoreFileNameKey)
        return true
    }


    private func fetchIds<T: NSManagedObject>(_ type: T.Type) -> [UUID] {
        let request = NSFetchRequest<NSDictionary>(entityName: String(describing: type))
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["id"]
        return ((try? context.fetch(request)) ?? []).compactMap { $0["id"] as? UUID }
    }

    // MARK: - 結果文字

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
        }
    }

    // MARK: - 分組

    /// 合併提案已依場次排好、收款碼在最後；連續同一場次的合成一組
    static func group(_ candidates: [DeletionCandidate]) -> [DeletionGroup] {
        var groups: [DeletionGroup] = []
        for candidate in candidates {
            if let last = groups.last, last.items.first?.eventId == candidate.eventId {
                groups[groups.count - 1] = DeletionGroup(id: last.id, eventName: last.eventName,
                                                         items: last.items + [candidate])
            } else {
                groups.append(DeletionGroup(id: candidate.eventId?.uuidString ?? "qrCodes",
                                            eventName: candidate.eventName, items: [candidate]))
            }
        }
        return groups
    }
}
