//
//  NetworkStatus.swift
//  Tilli
//
//  現在有沒有網路。只用來決定要不要問追蹤與載入廣告，收銀不看這個。
//

import Network

enum NetworkStatus {
    static func isOnline() async -> Bool {
        for await path in NWPathMonitor() {
            return path.status == .satisfied
        }
        return false
    }
}
