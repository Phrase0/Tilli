//
//  BackupViewModel.swift
//  Tilli
//
//  「我的」頁的備份區：自動備份開關與狀態（上次備份時間與檔名、上次還原前備份的檔名）、匯出整個 App、
//  換新手機（產生換機檔，分享完成後這台的場次與收款碼交給新手機，spec §9.6）、
//  「從檔案選擇」一個 .tilli 在背景讀檔解碼後交給匯入流程。
//  自動備份在背景寫完（`autoBackupDidFinish`）或 App 回到前景（View 呼叫 `load()`）時更新狀態。
//

import Foundation
import CoreData
import Combine

@MainActor
final class BackupViewModel: ObservableObject {

    enum ExportError: Error { case writeFailed }

    @Published private(set) var isAutoBackupEnabled: Bool
    @Published private(set) var status: BackupStatus
    /// 匯出中（產生檔案）
    @Published private(set) var isExporting = false
    /// 正在讀取與解碼從「檔案」選的 .tilli
    @Published private(set) var isReadingPickedFile = false
    /// 有值時打開分享面板
    @Published var shareItem: ShareFileItem?
    /// 分享完成後顯示「匯出成功」
    @Published var showExportSuccess = false
    /// 換機檔分享完成、已交給新手機
    @Published var showTransferSuccess = false
    /// 「換新手機」的確認視窗
    @Published var showTransferConfirm = false
    /// 有值時打開匯入流程
    @Published var importRequest: ImportFileRequest?
    /// 有值時顯示錯誤提示
    @Published var errorMessage: String?

    private let context: NSManagedObjectContext
    private let resolveICloud: () async -> BackupStore
    private let defaults: UserDefaults
    private let now: () -> Date
    private var iCloudAvailable = false
    private var autoBackupObserver: AnyCancellable?
    /// 正在分享的換機檔的換機代碼；分享完成才交出擁有權
    private var pendingTransferCode: UUID?

    init(context: NSManagedObjectContext = PersistenceController.shared.container.viewContext,
         resolveICloud: @escaping () async -> BackupStore = { await BackupStore.iCloud() },
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.context = context
        self.resolveICloud = resolveICloud
        self.defaults = defaults
        self.now = now
        isAutoBackupEnabled = AutoBackupSetting.isEnabled(defaults: defaults)
        status = BackupStatus.make(defaults: defaults, iCloudAvailable: false)
        autoBackupObserver = NotificationCenter.default.publisher(for: .autoBackupDidFinish)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    /// 重新確認 iCloud 是否可用（可能剛在設定裡打開或關掉）並更新狀態
    func load() async {
        iCloudAvailable = await resolveICloud().isAvailable
        refresh()
    }

    func setAutoBackupEnabled(_ enabled: Bool) {
        AutoBackupSetting.setEnabled(enabled, defaults: defaults)
        isAutoBackupEnabled = enabled
        refresh()
    }

    private func refresh() {
        isAutoBackupEnabled = AutoBackupSetting.isEnabled(defaults: defaults)
        status = BackupStatus.make(defaults: defaults, iCloudAvailable: iCloudAvailable)
    }

    // MARK: - 狀態文字

    /// 開關關閉：「自動備份已關閉」；打開：「上次備份：<時間>」／「尚未備份」，iCloud 不可用時「iCloud 未開啟」
    var statusText: String {
        guard status.isEnabled else {
            // 自動備份已關閉
            return String.localized("backupStatusOff")
        }
        guard status.iCloudAvailable else {
            // iCloud 未開啟
            return String.localized("backupStatusICloudOff")
        }
        guard let last = status.lastBackupAt else {
            // 尚未備份
            return String.localized("backupStatusNever")
        }
        // 上次備份：%@
        return String.localized("backupStatusLast \(DateFormatter.dateTime.string(from: last))")
    }

    /// 狀態下方的檔名：開關打開、iCloud 可用且備份過時才有
    var lastBackupFileName: String? {
        guard status.isEnabled, status.iCloudAvailable, status.lastBackupAt != nil else { return nil }
        return status.lastBackupFileName
    }

    /// 上次還原前備份的檔名（沒還原過為 nil）
    var lastPreRestoreFileName: String? { status.lastPreRestoreFileName }

    // MARK: - 匯出

    /// 「匯出備份」：產生整個 App 的 .tilli 檔後打開分享面板
    func exportAll() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }
        await Task.waitForNextFrame()
        do {
            shareItem = ShareFileItem(url: try await makeExportFile())
        } catch {
            // 匯出失敗，請再試一次
            errorMessage = String.localized("backupExportFailed")
        }
    }

    /// 整個 App 的 .tilli 暫存檔：讀資料在主執行緒（viewContext），編碼與寫檔在背景
    func makeExportFile() async throws -> URL {
        let date = now()
        let deviceName = DeviceName.current(defaults: defaults)
        do {
            let snapshot = try BackupExporter.snapshot(scope: .full, context: context,
                                                       deviceName: deviceName,
                                                       appVersion: Bundle.main.appVersion, now: date)
            return try await BackupFileIO.writeShareFileInBackground(
                snapshot, title: BackupFileIO.fullExportTitle(deviceName: deviceName), date: date)
        } catch {
            throw ExportError.writeFailed
        }
    }

    /// 「換新手機」確認後：產生換機檔（這台擁有的場次與收款碼寫成換機代碼）後打開分享面板。
    /// 分享完成前這台什麼都不變
    func exportTransfer() async {
        guard !isExporting else { return }
        isExporting = true
        defer { isExporting = false }
        await Task.waitForNextFrame()
        let date = now()
        let code = UUID()
        let deviceName = DeviceName.current(defaults: defaults)
        do {
            let snapshot = try BackupExporter.snapshot(scope: .full, context: context, deviceName: deviceName,
                                                       appVersion: Bundle.main.appVersion, now: date,
                                                       transferCode: code)
            let url = try await BackupFileIO.writeShareFileInBackground(
                snapshot, title: BackupFileIO.transferExportTitle(deviceName: deviceName), date: date)
            pendingTransferCode = code
            shareItem = ShareFileItem(url: url)
        } catch {
            // 匯出失敗，請再試一次
            errorMessage = String.localized("backupExportFailed")
        }
    }

    /// 分享面板回報結果：真的傳出或存好就跳「匯出成功」（與 CSV 匯出同寫法）；取消不跳。
    /// 換機檔分享完成時，這台擁有的場次與收款碼交給新手機（spec §9.6）
    func shareFinished(completed: Bool) {
        shareItem = nil
        let transferCode = pendingTransferCode
        pendingTransferCode = nil
        guard completed else { return }
        if let transferCode {
            guard OwnershipTransfer.handOver(to: transferCode, context: context, now: now(), defaults: defaults) else {
                // 匯出失敗，請再試一次
                errorMessage = String.localized("backupExportFailed")
                return
            }
            showTransferSuccess = true
        } else {
            showExportSuccess = true
        }
    }

    // MARK: - 還原

    /// 「從檔案選擇」選完：背景讀檔與解碼後打開匯入流程
    func importPickedFile(_ result: Result<URL, Error>) async {
        guard !isReadingPickedFile else { return }
        isReadingPickedFile = true
        defer { isReadingPickedFile = false }
        do {
            let url = try result.get()
            let data = try await Task.detached(priority: .userInitiated) {
                try BackupFileIO.readExternal(url)
            }.value
            importRequest = await ImportFileRequest.decoding(data, sourceFileName: url.lastPathComponent)
        } catch {
            // 檔案無法讀取
            errorMessage = String.localized("importErrorUnreadable")
        }
    }
}
