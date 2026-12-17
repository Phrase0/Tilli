//
//  TrackingPermission.swift
//  Tilli
//
//  iOS 的追蹤詢問，唯一碰 AppTrackingTransparency 的檔案。iOS 只會問一次；選哪個都能看廣告，所以不回傳結果。
//

import AppTrackingTransparency

@MainActor
protocol TrackingPermission: AnyObject {
    /// 已經問過，或系統設定不允許問
    var isDecided: Bool { get }
    func request() async
}

@MainActor
final class AppTrackingPermission: TrackingPermission {
    var isDecided: Bool { ATTrackingManager.trackingAuthorizationStatus != .notDetermined }

    func request() async {
        _ = await ATTrackingManager.requestTrackingAuthorization()
    }
}
