//
//  MyView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/28.
//

import SwiftUI

struct MyView: View {

    @StateObject private var profileViewModel = ProfileEditViewModel()
    @AppStorage("debugIsPro") private var isPro = false

    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"
    @AppStorage("calculatorEnabled") private var calculatorEnabled = true
    @AppStorage("darkModeEnabled") private var darkModeEnabled = false
    @AppStorage("notificationsEnabled") private var notificationsEnabled = false

    @State private var showTilliProSheet = false

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    userInfoCard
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
        .onAppear { profileViewModel.load() }
    }

    // MARK: - 用戶資訊卡片

    private var userInfoCard: some View {
        VStack(spacing: DesignSystem.Spacing.md) {
            userInfo
        }
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
        .shadow(color: DesignSystem.Shadow.cardColor, radius: DesignSystem.Shadow.cardRadius,
                x: DesignSystem.Shadow.cardX, y: DesignSystem.Shadow.cardY)
    }

    private var userInfo: some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            profileImageView

            let name = profileViewModel.profile?.name ?? ""
            Text(name.isEmpty ? String.localized("myNoName") : name)
                .font(DesignSystem.Typography.title2)
                .foregroundColor(DesignSystem.ColorToken.ink)

            Spacer()

            // 編輯個人資料（靠右）
            NavigationLink {
                ProfileEditView()
            } label: {
                Image(systemName: "pencil")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .padding(DesignSystem.Spacing.xs)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(Text("myEditProfile"))
        }
    }

    // MARK: - 頭像

    @ViewBuilder
    private var profileImageView: some View {
        if let image = profileViewModel.displayImage {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 60, height: 60)
                .clipShape(Circle())
        } else {
            nameInitialsView(name: profileViewModel.profile?.name ?? "")
        }
    }

    private func nameInitialsView(name: String) -> some View {
        ZStack {
            Circle()
                .fill(DesignSystem.ColorToken.quietFill)
                .frame(width: 60, height: 60)

            if name.isEmpty {
                Image(systemName: "person.fill")
                    .font(DesignSystem.Typography.title2)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            } else {
                Text(String(name.prefix(2)))
                    .font(DesignSystem.Typography.title2)
                    .foregroundColor(DesignSystem.ColorToken.ink)
            }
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
                    Text(verbatim: DeviceName.current())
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
                Text(verbatim: appVersion)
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

            rowDivider

            // 通知
            menuRow(icon: "bell", titleKey: "myNotifications") {
                Toggle("", isOn: $notificationsEnabled)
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
