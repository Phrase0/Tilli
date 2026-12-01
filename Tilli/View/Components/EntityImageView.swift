//
//  EntityImageView.swift
//  Tilli
//
//  Created by Peiyun on 2026/2/6.
//  可重用圖片元件：有本機圖片資料就顯示，否則顯示 placeholder
//

import SwiftUI

/// 圖片元件
/// 1. `imageData` 有值 → 顯示本地圖片
/// 2. 沒有 → 灰色 placeholder
struct EntityImageView: View {
    let imageData: Data?
    let contentMode: SwiftUI.ContentMode

    var body: some View {
        if let data = imageData, let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: contentMode)
        } else {
            Rectangle()
                .foregroundColor(Color(.systemGray5))
                .overlay(
                    Image(systemName: "photo")
                        .foregroundColor(.gray)
                )
        }
    }
}
