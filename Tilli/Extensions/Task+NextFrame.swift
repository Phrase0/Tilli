//
//  Task+NextFrame.swift
//  Tilli
//

import Foundation

extension Task where Success == Never, Failure == Never {
    /// 進入長時間工作前讓出約一個畫面更新的時間，剛設好的進度指示才畫得出來
    static func waitForNextFrame() async {
        try? await Task.sleep(nanoseconds: 16_000_000)
    }
}
