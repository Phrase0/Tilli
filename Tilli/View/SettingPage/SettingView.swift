//
//  SettingView.swift
//  Tilli
//
//  Created by Peiyun on 2025/7/28.
//

import SwiftUI

struct SettingView: View {

    @EnvironmentObject private var membershipStore: MembershipStore

    @AppStorage("selectedLanguage") private var selectedLanguage = "zh-Hant"
    @AppStorage("calculatorEnabled") private var calculatorEnabled = true
    @AppStorage("darkModeEnabled") private var darkModeEnabled = false

    @State private var showPaywall = false
    @State private var showMembershipDetail = false
    /// 收銀裝置名稱（沒設定時是裝置型號）；每次回到這頁重讀
    @State private var deviceName = DeviceName.current()

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: DesignSystem.Spacing.lg) {
                    MembershipCard(status: membershipStore.status, action: openMembership)
                    shopSection
                    dataSection
                    preferenceSection
                    aboutSection
                    #if DEBUG
                    debugSection
                    #endif
                }
                .padding(.horizontal, DesignSystem.Spacing.md)
                .padding(.top, DesignSystem.Spacing.md)
                .padding(.bottom, DesignSystem.Spacing.lg)
            }
        }
        .background(DesignSystem.ColorToken.paper)
        // 設定
        .navigationTitle(String.localized("settingPageTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) {
            PaywallView(reason: nil)
        }
        .navigationDestination(isPresented: $showMembershipDetail) {
            MembershipDetailView()
        }
        .onAppear {
            deviceName = DeviceName.current()
        }
    }

    private func openMembership() {
        if membershipStore.status.isEntitled {
            showMembershipDetail = true
        } else {
            showPaywall = true
        }
    }

    // MARK: - 各組

    private var shopSection: some View {
        // 店家
        section("settingSectionShop") {
            // 收銀裝置名稱
            NavigationLink {
                DeviceNameEditView()
            } label: {
                menuRow(icon: "iphone", titleKey: "settingDeviceName") {
                    Text(verbatim: deviceName)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    chevron
                }
            }

            rowDivider

            // 我的收款碼
            NavigationLink {
                QRCodeListView()
            } label: {
                menuRow(icon: "qrcode", titleKey: "settingQrCode") { chevron }
            }
        }
    }

    private var dataSection: some View {
        // 資料
        section("settingSectionData") {
            // 備份與還原
            NavigationLink {
                BackupView()
            } label: {
                menuRow(icon: "externaldrive", titleKey: "backupTitle") { chevron }
            }

            rowDivider

            // 最近刪除
            NavigationLink {
                RecentlyDeletedView()
            } label: {
                menuRow(icon: "trash", titleKey: "recentlyDeletedTitle") { chevron }
            }
        }
    }

    private var preferenceSection: some View {
        // 偏好
        section("settingSectionPreference") {
            // 語言
            menuRow(icon: "globe", titleKey: "settingLanguage") {
                Picker("", selection: $selectedLanguage) {
                    Text(verbatim: "中文").tag("zh-Hant")
                    Text(verbatim: "English").tag("en")
                }
                .labelsHidden()
                .tint(DesignSystem.ColorToken.muted)
            }

            rowDivider

            // 計算機功能
            menuRow(icon: "questionmark.circle", titleKey: "settingCalculator") {
                Toggle("", isOn: $calculatorEnabled)
                    .labelsHidden()
            }

            rowDivider

            // 深色模式
            menuRow(icon: "moon", titleKey: "settingDarkMode") {
                Toggle("", isOn: $darkModeEnabled)
                    .labelsHidden()
            }
        }
    }

    private var aboutSection: some View {
        // 關於
        section("settingSectionAbout") {
            // App 版本
            menuRow(icon: "info.circle", titleKey: "settingAppVersion") {
                Text(verbatim: Bundle.main.appVersion)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }

            rowDivider

            // 隱私權政策
            Link(destination: MembershipLinks.privacy) {
                menuRow(icon: "hand.raised", titleKey: "paywallPrivacy") { externalLinkMark }
            }

            rowDivider

            // 使用條款
            Link(destination: MembershipLinks.terms) {
                menuRow(icon: "doc.text", titleKey: "paywallTerms") { externalLinkMark }
            }
        }
    }

    #if DEBUG
    /// 手動測試用：切換會員狀態。只有 Debug 建置有，文字不翻譯
    private var debugSection: some View {
        section(Text(verbatim: "測試用（Debug）")) {
            HStack {
                Text(verbatim: "會員狀態")
                    .font(DesignSystem.Typography.body)
                Spacer()
                Picker("", selection: Binding(get: { membershipStore.debugOverride },
                                              set: { membershipStore.debugOverride = $0 })) {
                    Text(verbatim: "真實狀態").tag(DebugMembershipStatus?.none)
                    ForEach(DebugMembershipStatus.allCases) { option in
                        Text(verbatim: option.title).tag(Optional(option))
                    }
                }
                .labelsHidden()
                .tint(DesignSystem.ColorToken.muted)
            }
            .padding(.horizontal, DesignSystem.Spacing.md)
            .padding(.vertical, DesignSystem.Spacing.sm)
        }
    }
    #endif

    // MARK: - 共用元件

    private func section<Content: View>(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        section(Text(titleKey), content: content)
    }

    private func section<Content: View>(_ title: Text, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            title
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
                .padding(.leading, DesignSystem.Spacing.md)

            VStack(spacing: 0, content: content)
                .background(DesignSystem.ColorToken.cardSurface)
                .cornerRadius(DesignSystem.Radius.md)
                .shadow(color: DesignSystem.Shadow.cardColor, radius: DesignSystem.Shadow.cardRadius,
                        x: DesignSystem.Shadow.cardX, y: DesignSystem.Shadow.cardY)
        }
    }

    private func menuRow<Trailing: View>(
        icon: String,
        titleKey: LocalizedStringKey,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: icon)
                .foregroundColor(DesignSystem.ColorToken.muted)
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

    /// 點了會離開 App、用瀏覽器打開
    private var externalLinkMark: some View {
        Image(systemName: "arrow.up.right")
            .font(DesignSystem.Typography.caption)
            .foregroundColor(DesignSystem.ColorToken.muted)
    }

    private var rowDivider: some View {
        Divider()
            .padding(.leading, DesignSystem.Spacing.md + 24 + DesignSystem.Spacing.sm)
    }
}

#if DEBUG
private extension DebugMembershipStatus {
    var title: String {
        switch self {
        case .none: return "非會員"
        case .trial: return "試用中"
        case .member: return "會員"
        case .confirmingRenewal: return "確認續訂中"
        case .cancelledActive: return "已取消、還沒到期"
        case .gracePeriod: return "扣款失敗"
        case .expired: return "已結束"
        }
    }
}
#endif
