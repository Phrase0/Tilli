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
    private let defaults: UserDefaults
    private let now: () -> Date

    private var proposal: MergeProposal?
    private var localSnapshot: BackupSnapshot?

    init(data: Data,
         context: NSManagedObjectContext = PersistenceController.shared.container.viewContext,
         backupStores: BackupStores = .live,
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.context = context
        self.backupStores = backupStores
        self.defaults = defaults
        self.now = now
        do {
            snapshot = try BackupCodec.decode(data)
            step = .chooseMode
        } catch let error as BackupError {
            snapshot = nil
            step = .failed(error)
        } catch {
            snapshot = nil
            step = .failed(.unreadable)
        }
    }

    // MARK: - 檔案資訊

    var scope: BackupScope? { snapshot?.manifest.scope }

    /// 單一場次檔的場次名稱；整個 App 的備份為 nil
    var eventTitle: String? {
        guard let snapshot, case .event(let id) = snapshot.manifest.scope else { return nil }
        return snapshot.events.first { $0.id == id }?.title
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

    func confirmOverwrite() async {
        overwriteConfirmation = nil
        await write(.overwrite)
    }

    // MARK: - 合併

    /// 算出合併提案；有要問的就進清單，沒有就直接寫入
    func chooseMerge() async {
        guard let snapshot else { return }
        let local: BackupSnapshot
        do {
            local = try BackupExporter.snapshot(scope: .full, context: context,
                                                deviceName: DeviceName.current(defaults: defaults),
                                                appVersion: Bundle.main.appVersion, now: now())
        } catch {
            step = .failed(.writeFailed)
            return
        }
        let p = BackupMerger.propose(local: local, incoming: snapshot)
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
            try BackupImporter.overwrite(with: s, context: context)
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

    /// 還原前備份：一律寫本機；自動備份開關打開且 iCloud 可用時也寫 iCloud（失敗不擋）。
    /// 本機寫不進去就不匯入。
    private func writePreRestoreBackup(at date: Date) async -> Bool {
        let data: Data
        do {
            let current = try BackupExporter.snapshot(scope: .full, context: context,
                                                      deviceName: DeviceName.current(defaults: defaults),
                                                      appVersion: Bundle.main.appVersion, now: date)
            data = try BackupCodec.encode(current)
            try backupStores.local.write(data, createdAt: date)
        } catch {
            return false
        }
        backupStores.local.prune(keep: AutoBackupPolicy.keepCount)

        if AutoBackupSetting.isEnabled(defaults: defaults) {
            let iCloud = await backupStores.iCloud()
            if iCloud.isAvailable, (try? iCloud.write(data, createdAt: date)) != nil {
                iCloud.prune(keep: AutoBackupPolicy.keepCount)
            }
        }
        return true
    }

    private func fetchIds<T: NSManagedObject>(_ type: T.Type) -> [UUID] {
        let request = NSFetchRequest<NSDictionary>(entityName: String(describing: type))
        request.resultType = .dictionaryResultType
        request.propertiesToFetch = ["id"]
        return ((try? context.fetch(request)) ?? []).compactMap { $0["id"] as? UUID }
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
