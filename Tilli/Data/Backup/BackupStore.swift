//
//  BackupStore.swift
//  Tilli
//
//  備份檔存放的資料夾（iCloud 容器 Documents/ 或本機 Application Support/Backups/）。
//  檔名 Tilli-<裝置名稱>-yyyyMMdd-HHmmss.tilli（UTC）：同一個 Apple ID 的多台裝置共用 iCloud 資料夾，
//  靠裝置名稱分辨是哪台的備份、各自只清自己的舊檔。舊格式 Tilli-yyyyMMdd-HHmmss.tilli 照樣列出（沒有裝置名稱）。
//  iCloud 尚未下載的檔案在目錄裡是 ".<檔名>.icloud" 佔位檔，list() 會列出並標示 isDownloaded == false。
//

import Foundation

struct BackupFile: Equatable {
    let url: URL
    let createdAt: Date
    /// 檔名裡的裝置名稱（已整理過的）；舊格式檔名為 nil
    let deviceName: String?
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
    /// "yyyyMMdd-HHmmss" 的長度
    private static let stampLength = 15

    /// 放進檔名的裝置名稱：經 `BackupFileIO.fileNameSafe` 整理、去掉開頭的「.」（避免變成隱藏檔），空的用 "device"
    static func sanitizedDeviceName(_ name: String) -> String {
        var cleaned = Substring(BackupFileIO.fileNameSafe(name))
        while cleaned.hasPrefix(".") { cleaned = cleaned.dropFirst() }
        let result = cleaned.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "device" : result
    }

    static func fileName(for date: Date, deviceName: String) -> String {
        prefix + sanitizedDeviceName(deviceName) + "-" + formatter.string(from: date) + ext
    }

    /// 解析 "Tilli-<裝置>-yyyyMMdd-HHmmss.tilli"（裝置名稱可含「-」）或舊格式 "Tilli-yyyyMMdd-HHmmss.tilli"；
    /// 格式不符回傳 nil
    static func parse(fileName name: String) -> (createdAt: Date, deviceName: String?)? {
        guard name.hasPrefix(prefix), name.hasSuffix(ext) else { return nil }
        let body = name.dropFirst(prefix.count).dropLast(ext.count)
        guard body.count >= stampLength,
              let date = formatter.date(from: String(body.suffix(stampLength))) else { return nil }
        if body.count == stampLength { return (date, nil) }
        let head = body.dropLast(stampLength)
        guard head.count >= 2, head.hasSuffix("-") else { return nil }
        return (date, String(head.dropLast()))
    }

    // MARK: - 寫、列、讀、刪

    @discardableResult
    func write(_ data: Data, createdAt: Date, deviceName: String) throws -> URL {
        guard let directory else { throw BackupStoreError.unavailable }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.fileName(for: createdAt, deviceName: deviceName))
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
            if let parsed = Self.parse(fileName: name) {
                files.append(BackupFile(url: url, createdAt: parsed.createdAt, deviceName: parsed.deviceName,
                                        isDownloaded: true))
            } else if let real = Self.placeholderTarget(of: name), let parsed = Self.parse(fileName: real) {
                files.append(BackupFile(url: url, createdAt: parsed.createdAt, deviceName: parsed.deviceName,
                                        isDownloaded: false))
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
        let name = file.url.lastPathComponent
        let realURL = file.url.deletingLastPathComponent()
            .appendingPathComponent(Self.placeholderTarget(of: name) ?? name)
        try? fileManager.startDownloadingUbiquitousItem(at: realURL)
        let deadline = Date().addingTimeInterval(downloadTimeout)
        while !fileManager.fileExists(atPath: realURL.path) {
            if Date() >= deadline { throw BackupStoreError.downloadTimedOut }
            try await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }
        return try Data(contentsOf: realURL)
    }

    /// 只留最新的 keep 份，其餘刪除（失敗略過）。
    /// 給 `deviceName` 時只算、只刪這台的檔（iCloud 資料夾可能有同一個 Apple ID 其他裝置的備份）；
    /// nil 時算整個資料夾（本機資料夾只有這台的檔）
    func prune(keep: Int, deviceName: String? = nil) {
        let mine = deviceName.map(Self.sanitizedDeviceName)
        let candidates = list().filter { mine == nil || $0.deviceName == mine }
        for file in candidates.dropFirst(max(keep, 0)) {
            try? fileManager.removeItem(at: file.url)
        }
    }
}
