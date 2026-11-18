//
//  BackupViewModel.swift
//  Tilli
//
//  「我的」頁的備份區：自動備份開關與狀態、匯出整個 App、列出可還原的備份（本機＋iCloud）。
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

    // MARK: - 匯出、讀取

    /// 整個 App 的 .tilli 暫存檔，交給分享面板
    func makeExportFile() throws -> URL {
        let date = now()
        do {
            let snapshot = try BackupExporter.snapshot(scope: .full, context: context,
                                                       deviceName: DeviceName.current(defaults: defaults),
                                                       appVersion: Bundle.main.appVersion, now: date)
            // 全部
            return try BackupFileIO.writeShareFile(try BackupCodec.encode(snapshot),
                                                   title: String.localized("backupFileNameAll"), date: date)
        } catch {
            throw ExportError.writeFailed
        }
    }

    /// 讀取清單上的備份（iCloud 未下載的會先下載）
    func read(_ entry: Entry) async throws -> Data {
        switch entry.source {
        case .local:
            return try await localStore.read(entry.file)
        case .iCloud:
            guard let iCloudStore else { throw BackupStoreError.unavailable }
            return try await iCloudStore.read(entry.file)
        }
    }
}
