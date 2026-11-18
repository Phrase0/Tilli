//
//  BackupStore.swift
//  Tilli
//
//  備份檔存放的資料夾（iCloud 容器 Documents/ 或本機 Application Support/Backups/）。
//  檔名 Tilli-yyyyMMdd-HHmmss.tilli（UTC）。iCloud 尚未下載的檔案在目錄裡是
//  ".<檔名>.icloud" 佔位檔，list() 會列出並標示 isDownloaded == false。
//

import Foundation

struct BackupFile: Equatable {
    let url: URL
    let createdAt: Date
    let isDownloaded: Bool
}

enum BackupStoreError: Error {
    case unavailable
    case downloadTimedOut
}

final class BackupStore {
    static let iCloudContainerId = "iCloud.com.little.neroli.studio.Tilli"

    private let directory: URL?
    private let fileManager: FileManager
    private let downloadTimeout: TimeInterval
    private let pollInterval: TimeInterval

    init(directory: URL?, fileManager: FileManager = .default,
         downloadTimeout: TimeInterval = 60, pollInterval: TimeInterval = 0.5) {
        self.directory = directory
        self.fileManager = fileManager
        self.downloadTimeout = downloadTimeout
        self.pollInterval = pollInterval
    }

    var isAvailable: Bool { directory != nil }

    // MARK: - 建立

    /// iCloud 容器的備份資料夾。`url(forUbiquityContainerIdentifier:)` 可能很慢，
    /// 在背景佇列解析，呼叫端 await；沒登入 iCloud、關掉 iCloud Drive 或沒有 iCloud
    /// entitlement 時回傳不可用的 store（directory == nil），不拋錯。
    static func iCloud() async -> BackupStore {
        let url: URL? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let root = FileManager.default.url(forUbiquityContainerIdentifier: iCloudContainerId)
                continuation.resume(returning: root?.appendingPathComponent("Documents", isDirectory: true))
            }
        }
        return BackupStore(directory: url)
    }

    /// 本機備份資料夾（還原前備份用，iCloud 不可用時也能救回）
    static func local(fileManager: FileManager = .default) -> BackupStore {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return BackupStore(directory: base?.appendingPathComponent("Backups", isDirectory: true),
                           fileManager: fileManager)
    }

    // MARK: - 檔名

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    private static let prefix = "Tilli-"
    private static let ext = ".tilli"

    static func fileName(for date: Date) -> String {
        prefix + formatter.string(from: date) + ext
    }

    /// 由 "Tilli-yyyyMMdd-HHmmss.tilli" 解析建立時間；格式不符回傳 nil
    static func createdAt(fromFileName name: String) -> Date? {
        guard name.hasPrefix(prefix), name.hasSuffix(ext) else { return nil }
        let stamp = String(name.dropFirst(prefix.count).dropLast(ext.count))
        return formatter.date(from: stamp)
    }

    // MARK: - 寫、列、讀、刪

    @discardableResult
    func write(_ data: Data, createdAt: Date) throws -> URL {
        guard let directory else { throw BackupStoreError.unavailable }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.fileName(for: createdAt))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 新到舊。含 iCloud 尚未下載的佔位檔。
    func list() -> [BackupFile] {
        guard let directory,
              let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        var files: [BackupFile] = []
        for name in names {
            let url = directory.appendingPathComponent(name)
            if let date = Self.createdAt(fromFileName: name) {
                files.append(BackupFile(url: url, createdAt: date, isDownloaded: true))
            } else if let real = Self.placeholderTarget(of: name),
                      let date = Self.createdAt(fromFileName: real) {
                files.append(BackupFile(url: url, createdAt: date, isDownloaded: false))
            }
        }
        return files.sorted { $0.createdAt > $1.createdAt }
    }

    /// ".Tilli-….tilli.icloud" → "Tilli-….tilli"
    private static func placeholderTarget(of name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    /// 讀檔內容。佔位檔先要求 iCloud 下載，輪詢到檔案出現；逾時拋 downloadTimedOut。
    func read(_ file: BackupFile) async throws -> Data {
        if file.isDownloaded { return try Data(contentsOf: file.url) }
        let realURL = file.url.deletingLastPathComponent()
            .appendingPathComponent(Self.fileName(for: file.createdAt))
        try? fileManager.startDownloadingUbiquitousItem(at: realURL)
        let deadline = Date().addingTimeInterval(downloadTimeout)
        while !fileManager.fileExists(atPath: realURL.path) {
            if Date() >= deadline { throw BackupStoreError.downloadTimedOut }
            try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
        return try Data(contentsOf: realURL)
    }

    /// 只留最新的 keep 份，其餘刪除（失敗略過）
    func prune(keep: Int) {
        for file in list().dropFirst(max(keep, 0)) {
            try? fileManager.removeItem(at: file.url)
        }
    }
}
