//
//  RootTabView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/28.
//

import SwiftUI

struct RootTabView: View {
    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"
    @AppStorage("darkModeEnabled") private var darkModeEnabled = false

    var body: some View {
        NavigationStack {
            EventsView()
        }
        .preferredColorScheme(darkModeEnabled ? .dark : .light)
    }
}
