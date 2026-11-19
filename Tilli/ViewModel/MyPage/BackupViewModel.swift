//
//  BackupViewModel.swift
//  Tilli
//
//  「我的」頁的備份區：自動備份開關與狀態、匯出整個 App、列出可還原的備份（本機＋iCloud），
//  讀取選到的備份或「檔案」裡的 .tilli，在背景解碼後交給匯入流程。
//

import Foundation
import CoreData

@MainActor
final class BackupViewModel: ObservableObject {

    /// 「從備份還原」清單的一列
    struct Entry: Identifiable, Equatable {
        enum Source { case local, iCloud }
        let file: BackupFile
        let source: Source
        var id: URL { file.url }
    }

    enum ExportError: Error { case writeFailed }

    @Published private(set) var isAutoBackupEnabled: Bool
    @Published private(set) var status: BackupStatus
    @Published private(set) var entries: [Entry] = []
    /// 匯出中（產生檔案）
    @Published private(set) var isExporting = false
    /// 正在讀取（含 iCloud 下載）與解碼的備份
    @Published private(set) var loadingEntryId: URL?
    /// 正在讀取與解碼從「檔案」選的 .tilli
    @Published private(set) var isReadingPickedFile = false
    /// 有值時打開分享面板
    @Published var shareItem: ShareFileItem?
    /// 有值時打開匯入流程
    @Published var importRequest: ImportFileRequest?
    /// 有值時顯示錯誤提示
    @Published var errorMessage: String?

    private let context: NSManagedObjectContext
    private let localStore: BackupStore
    private let resolveICloud: () async -> BackupStore
    private let defaults: UserDefaults
    private let now: () -> Date
    private var iCloudStore: BackupStore?

    init(context: NSManagedObjectContext = PersistenceController.shared.container.viewContext,
         localStore: BackupStore = .local(),
         resolveICloud: @escaping () async -> BackupStore = { await BackupStore.iCloud() },
         defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init) {
        self.context = context
        self.localStore = localStore
        self.resolveICloud = resolveICloud
        self.defaults = defaults
        self.now = now
        isAutoBackupEnabled = AutoBackupSetting.isEnabled(defaults: defaults)
        status = BackupStatus.make(defaults: defaults, iCloudAvailable: false)
    }

    /// 解析 iCloud（第一次較慢），更新狀態與備份清單
    func load() async {
        if iCloudStore == nil { iCloudStore = await resolveICloud() }
        refresh()
    }

    func setAutoBackupEnabled(_ enabled: Bool) {
        AutoBackupSetting.setEnabled(enabled, defaults: defaults)
        isAutoBackupEnabled = enabled
        refresh()
    }

    private func refresh() {
        let iCloudAvailable = iCloudStore?.isAvailable ?? false
        status = BackupStatus.make(defaults: defaults, iCloudAvailable: iCloudAvailable)
        let local = localStore.list().map { Entry(file: $0, source: .local) }
        let cloud = (iCloudStore?.list() ?? []).map { Entry(file: $0, source: .iCloud) }
        entries = (local + cloud).sorted { $0.file.createdAt > $1.file.createdAt }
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

    /// 清單一列的第二行：「這台手機」／「iCloud」，檔名有裝置名稱時接「・<裝置名稱>」
    func subtitle(for entry: Entry) -> String {
        let source = entry.source == .local
            ? String.localized("backupSourceLocal")   // 這台手機
            : String.localized("backupSourceICloud")  // iCloud
        guard let device = entry.file.deviceName else { return source }
        return source + "・" + device
    }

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
        do {
            let snapshot = try BackupExporter.snapshot(scope: .full, context: context,
                                                       deviceName: DeviceName.current(defaults: defaults),
                                                       appVersion: Bundle.main.appVersion, now: date)
            // 全部
            return try await BackupFileIO.writeShareFileInBackground(
                snapshot, title: String.localized("backupFileNameAll"), date: date)
        } catch {
            throw ExportError.writeFailed
        }
    }

    // MARK: - 還原

    /// 點清單上的備份：讀取（iCloud 未下載的先下載）、背景解碼後打開匯入流程
    func open(_ entry: Entry) async {
        guard loadingEntryId == nil else { return }
        loadingEntryId = entry.id
        defer { loadingEntryId = nil }
        do {
            importRequest = await ImportFileRequest.decoding(try await read(entry))
        } catch BackupStoreError.downloadTimedOut {
            // iCloud 下載逾時，請稍後再試
            errorMessage = String.localized("backupDownloadTimedOut")
        } catch {
            // 檔案無法讀取
            errorMessage = String.localized("importErrorUnreadable")
        }
    }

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
            importRequest = await ImportFileRequest.decoding(data)
        } catch {
            // 檔案無法讀取
            errorMessage = String.localized("importErrorUnreadable")
        }
    }

    /// 讀取清單上的備份（iCloud 未下載的會先下載）
    private func read(_ entry: Entry) async throws -> Data {
        switch entry.source {
        case .local:
            return try await localStore.read(entry.file)
        case .iCloud:
            guard let iCloudStore else { throw BackupStoreError.unavailable }
            return try await iCloudStore.read(entry.file)
        }
    }
}
