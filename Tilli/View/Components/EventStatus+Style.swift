//
//  EventStatus+Style.swift
//  Tilli
//

import SwiftUI

/// 場次狀態的標籤顏色（Model 不碰 UI，顏色放在 View 層）
extension EventStatus {
    var color: Color {
        switch self {
        case .ongoing: return DesignSystem.ColorToken.marketGreenLight
        case .completed: return DesignSystem.ColorToken.quietFill
        case .upcoming: return DesignSystem.ColorToken.quietFill
        }
    }

    var textColor: Color {
        switch self {
        case .ongoing: return DesignSystem.ColorToken.marketGreen
        case .completed: return DesignSystem.ColorToken.muted
        case .upcoming: return DesignSystem.ColorToken.muted
        }
    }
}
