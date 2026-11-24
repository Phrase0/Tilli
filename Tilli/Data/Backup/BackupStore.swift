//
//  BackupStore.swift
//  Tilli
//
//  App 自己寫的備份檔放的資料夾：iCloud 容器 Documents/（「檔案」App › iCloud 雲碟 › Tilli），
//  或 App 的 Documents/（「檔案」App › 我的 iPhone › Tilli）。
//  檔名 Tilli-<裝置名稱>-<種類>-yyyyMMdd_HHmmss.tilli（spec §7.5）：時間是手機所在地時區，
//  種類是 auto（自動備份）或 before-restore（還原前備份）。同一個 Apple ID 的多台裝置共用 iCloud 資料夾，
//  靠裝置名稱分辨，清理時只動這台、這個種類的檔。
//  還原不從這裡列清單，使用者用「從檔案選擇」挑檔案。
//

import Foundation

/// App 自己寫的備份檔種類（檔名用英文，不隨介面語言變）
enum BackupKind: String, CaseIterable {
    case auto
    case beforeRestore = "before-restore"
}

struct BackupFile: Equatable {
    let url: URL
    /// 檔名去掉 iCloud 佔位檔的「.」與「.icloud」後的名稱
    let fileName: String
    /// 清理排序用：檔案的建立時間，拿不到（例如 iCloud 佔位檔）時用檔名裡的時間
    let createdAt: Date
    /// 檔名裡的裝置名稱（已整理過的）
    let deviceName: String
    let kind: BackupKind
}

enum BackupStoreError: Error {
    case unavailable
}

final class BackupStore {
    static let iCloudContainerId = "iCloud.com.little.neroli.studio.Tilli"

    private let directory: URL?
    private let fileManager: FileManager

    init(directory: URL?, fileManager: FileManager = .default) {
        self.directory = directory
        self.fileManager = fileManager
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

    /// 這台的 Documents/（Info.plist 開了 UIFileSharingEnabled，「檔案」App › 我的 iPhone › Tilli 看得到）。
    /// 還原前備份放這裡，沒開 iCloud 也能自己挑檔案還原。
    static func local(fileManager: FileManager = .default) -> BackupStore {
        BackupStore(directory: fileManager.urls(for: .documentDirectory, in: .userDomainMask).first,
                    fileManager: fileManager)
    }

    // MARK: - 檔名

    private static let prefix = "Tilli-"
    private static let ext = ".tilli"
    /// "yyyyMMdd_HHmmss" 的長度
    private static let stampLength = 15

    /// 放進檔名的裝置名稱：經 `BackupFileIO.fileNameSafe` 整理、去掉開頭的「.」（避免變成隱藏檔），空的用 "device"
    static func sanitizedDeviceName(_ name: String) -> String {
        var cleaned = Substring(BackupFileIO.fileNameSafe(name))
        while cleaned.hasPrefix(".") { cleaned = cleaned.dropFirst() }
        let result = cleaned.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "device" : result
    }

    static func fileName(kind: BackupKind, date: Date, deviceName: String) -> String {
        let stamp = DateFormatter.fileTimestamp.string(from: date)
        return "\(prefix)\(sanitizedDeviceName(deviceName))-\(kind.rawValue)-\(stamp)\(ext)"
    }

    /// 解析 "Tilli-<裝置>-<種類>-yyyyMMdd_HHmmss.tilli"（裝置名稱可含「-」）；不是 App 寫的備份檔回傳 nil
    static func parse(fileName name: String) -> (deviceName: String, kind: BackupKind, stampedAt: Date)? {
        guard name.hasPrefix(prefix), name.hasSuffix(ext) else { return nil }
        let body = name.dropFirst(prefix.count).dropLast(ext.count)
        guard body.count > stampLength,
              let date = DateFormatter.fileTimestamp.date(from: String(body.suffix(stampLength))) else { return nil }
        let head = body.dropLast(stampLength)
        guard head.hasSuffix("-") else { return nil }
        let deviceAndKind = head.dropLast()
        for kind in BackupKind.allCases {
            let marker = "-" + kind.rawValue
            guard deviceAndKind.hasSuffix(marker) else { continue }
            let device = deviceAndKind.dropLast(marker.count)
            guard !device.isEmpty else { return nil }
            return (String(device), kind, date)
        }
        return nil
    }

    // MARK: - 寫、列、刪

    @discardableResult
    func write(_ data: Data, kind: BackupKind, createdAt: Date, deviceName: String) throws -> URL {
        guard let directory else { throw BackupStoreError.unavailable }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(Self.fileName(kind: kind, date: createdAt, deviceName: deviceName))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// 這個種類的備份檔，新到舊；`deviceName` 為 nil 時不分裝置。含 iCloud 尚未下載的佔位檔。
    func files(kind: BackupKind, deviceName: String? = nil) -> [BackupFile] {
        guard let directory,
              let names = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return [] }
        let device = deviceName.map(Self.sanitizedDeviceName)
        var files: [BackupFile] = []
        for name in names {
            let realName = Self.placeholderTarget(of: name) ?? name
            guard let parsed = Self.parse(fileName: realName), parsed.kind == kind,
                  device == nil || parsed.deviceName == device else { continue }
            let url = directory.appendingPathComponent(name)
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
            files.append(BackupFile(url: url, fileName: realName,
                                    createdAt: name == realName ? (created ?? parsed.stampedAt) : parsed.stampedAt,
                                    deviceName: parsed.deviceName, kind: parsed.kind))
        }
        return files.sorted { $0.createdAt > $1.createdAt }
    }

    /// ".Tilli-….tilli.icloud" → "Tilli-….tilli"
    private static func placeholderTarget(of name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return nil }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    /// 這個種類只留最新的 keep 份，其餘刪除（失敗略過）。
    /// `deviceName` 給了就只算、只刪這台的檔（iCloud 資料夾有同一個 Apple ID 其他裝置的備份）。
    /// `protecting` 是正在匯入的檔名：不算進份數、不刪（從最舊的那份還原時不會把它刪掉）。
    func prune(keep: Int, kind: BackupKind, deviceName: String? = nil, protecting: String? = nil) {
        let candidates = files(kind: kind, deviceName: deviceName).filter { $0.fileName != protecting }
        for file in candidates.dropFirst(max(keep, 0)) {
            try? fileManager.removeItem(at: file.url)
        }
    }
}
