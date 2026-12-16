//
//  MyView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/28.
//

import SwiftUI

struct MyView: View {

    @AppStorage("debugIsPro") private var isPro = false

    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"
    @AppStorage("calculatorEnabled") private var calculatorEnabled = true
    @AppStorage("darkModeEnabled") private var darkModeEnabled = false

    @State private var showTilliProSheet = false
    /// 收銀裝置名稱（沒設定時是裝置型號）；每次回到這頁重讀
    @State private var deviceName = DeviceName.current()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    menuCard
                    settingsCard
                }
                .padding(.horizontal, DesignSystem.Spacing.md)
                .padding(.top, DesignSystem.Spacing.md)
                .padding(.bottom, DesignSystem.Spacing.lg)
            }
        }
        .background(DesignSystem.ColorToken.paper)
        // 我的
        .navigationTitle(String.localized("myPageTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showTilliProSheet) {
            TilliProSheetView()
        }
        .onAppear {
            deviceName = DeviceName.current()
        }
    }

    // MARK: - 功能選單卡片

    private var menuCard: some View {
        VStack(spacing: 0) {
            // 會員方案
            Button(action: { showTilliProSheet = true }) {
                menuRow(icon: "crown.fill", iconColor: .orange, titleKey: "myMembership") {
                    if isPro {
                        // Pro 會員
                        Text("myProLabel")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(.orange)
                    } else {
                        // 免費版
                        Text("myFreeLabel")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    chevron
                }
            }

            rowDivider

            // 我的收款碼
            NavigationLink {
                QRCodeListView()
            } label: {
                menuRow(icon: "qrcode", titleKey: "myQrCode") {
                    chevron
                }
            }

            rowDivider

            // 收銀裝置名稱
            NavigationLink {
                DeviceNameEditView()
            } label: {
                menuRow(icon: "iphone", titleKey: "myDeviceName") {
                    Text(verbatim: deviceName)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    chevron
                }
            }

            rowDivider

            // 備份與還原
            NavigationLink {
                BackupView()
            } label: {
                menuRow(icon: "externaldrive", titleKey: "backupTitle") {
                    chevron
                }
            }

            rowDivider

            // 最近刪除（會員功能，目前還沒有權限檢查）
            NavigationLink {
                RecentlyDeletedView()
            } label: {
                menuRow(icon: "trash", titleKey: "recentlyDeletedTitle") {
                    chevron
                }
            }

            rowDivider

            // App Version
            menuRow(icon: "info.circle", titleKey: "myAppVersion") {
                Text(verbatim: Bundle.main.appVersion)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
        .shadow(color: DesignSystem.Shadow.cardColor, radius: DesignSystem.Shadow.cardRadius,
                x: DesignSystem.Shadow.cardX, y: DesignSystem.Shadow.cardY)
    }

    // MARK: - 設定卡片

    private var settingsCard: some View {
        VStack(spacing: 0) {
            // 語言
            menuRow(icon: "globe", titleKey: "myLanguage") {
                Picker("", selection: $selectedLanguage) {
                    Text(verbatim: "中文").tag("zh-Hant")
                    Text(verbatim: "English").tag("en")
                }
                .labelsHidden()
                .tint(DesignSystem.ColorToken.muted)
            }

            rowDivider

            // 計算機功能
            menuRow(icon: "questionmark.circle", titleKey: "myCalculator") {
                Toggle("", isOn: $calculatorEnabled)
                    .labelsHidden()
            }

            rowDivider

            // 深色模式
            menuRow(icon: "moon", titleKey: "myDarkMode") {
                Toggle("", isOn: $darkModeEnabled)
                    .labelsHidden()
            }
        }
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
        .shadow(color: DesignSystem.Shadow.cardColor, radius: DesignSystem.Shadow.cardRadius,
                x: DesignSystem.Shadow.cardX, y: DesignSystem.Shadow.cardY)
    }

    // MARK: - 共用元件

    private func menuRow<Trailing: View>(
        icon: String,
        iconColor: Color = DesignSystem.ColorToken.muted,
        titleKey: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: icon)
                .foregroundColor(iconColor)
                .frame(width: 24)

            Text(titleKey)
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.ink)

            Spacer()

            trailing()
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, DesignSystem.Spacing.sm)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(DesignSystem.Typography.caption)
            .foregroundColor(DesignSystem.ColorToken.muted)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, DesignSystem.Spacing.md + 24 + DesignSystem.Spacing.sm)
    }
}
