//
//  ImportFlowSteps.swift
//  Tilli
//
//  ImportFlowView 各步驟的畫面：選覆蓋或合併、刪除確認清單、復原清單、結果、無法匯入。
//

import SwiftUI

// MARK: - 選覆蓋或合併

struct ImportChooseModeStep: View {
    @ObservedObject var viewModel: ImportFlowViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                fileCard

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Button {
                        Task { await viewModel.chooseMerge() }
                    } label: {
                        // 合併
                        BackupButtonLabel(title: "importMerge")
                    }
                    .buttonStyle(.plain)
                    // 把檔案裡的新資料加進這台，這台原有的資料都保留；另一台刪掉的會先問你。
                    Text("importMergeHint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Button {
                        viewModel.requestOverwrite()
                    } label: {
                        // 覆蓋
                        BackupButtonLabel(title: "importOverwrite", kind: .destructive)
                    }
                    .buttonStyle(.plain)
                    Text(verbatim: overwriteHint)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }

                // 開始前會先自動備份這台目前的資料。
                Text("importPreBackupHint")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            .padding(DesignSystem.Spacing.md)
            .disabled(viewModel.isWorking)
        }
    }

    private var fileCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
            if let title = viewModel.eventTitle {
                // 場次「%@」
                Text("importFileEvent \(title)")
                    .font(DesignSystem.Typography.body).fontWeight(.semibold)
            } else {
                // 整個 App 的備份
                Text("importFileFull")
                    .font(DesignSystem.Typography.body).fontWeight(.semibold)
            }
            if let manifest = viewModel.snapshot?.manifest {
                // 來自 %1$@・%2$@
                Text("importFileFrom \(manifest.deviceName) \(DateFormatter.dateTime.string(from: manifest.createdAt))")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            if let snapshot = viewModel.snapshot {
                // %lld 個場次・%lld 筆交易
                Text("importFileCounts \(snapshot.events.filter { $0.deletedAt == nil }.count) \(snapshot.transactions.count)")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
        }
        .foregroundColor(DesignSystem.ColorToken.ink)
        .backupCard()
    }

    private var overwriteHint: String {
        if let title = viewModel.eventTitle {
            // 只把這台的「%@」換成檔案裡的版本，其他場次不動。
            return String.localized("importOverwriteHintEvent \(title)")
        }
        // 這台的資料全部換成備份的內容。
        return String.localized("importOverwriteHintFull")
    }
}

// MARK: - 另一台刪除了這些資料

struct ImportDeletionsStep: View {
    @ObservedObject var viewModel: ImportFlowViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                        // 另一台刪除了這些資料
                        Text("importDeletionsTitle")
                            .font(DesignSystem.Typography.title2)
                        // 勾選的會在這台刪除；沒勾的保留
                        Text("importDeletionsHint")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    .foregroundColor(DesignSystem.ColorToken.ink)

                    ForEach(viewModel.deletionGroups) { group in
                        groupCard(group)
                    }

                    if !viewModel.blocked.isEmpty {
                        blockedCard
                    }
                }
                .padding(DesignSystem.Spacing.md)
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    Task { await viewModel.keepAllDeletions() }
                } label: {
                    // 全部保留
                    BackupButtonLabel(title: "importKeepAll", kind: .secondary)
                }
                Button {
                    Task { await viewModel.deleteSelected() }
                } label: {
                    // 刪除勾選的 (%lld)
                    BackupButtonLabel(title: "importDeleteSelected \(viewModel.selectedDeletions.count)",
                                      kind: .destructive, isEnabled: !viewModel.selectedDeletions.isEmpty)
                }
                .disabled(viewModel.selectedDeletions.isEmpty)
            }
            .buttonStyle(.plain)
            .padding(DesignSystem.Spacing.md)
            .background(DesignSystem.ColorToken.cardSurface)
            .disabled(viewModel.isWorking)
        }
    }

    private func groupCard(_ group: DeletionGroup) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            if let name = group.eventName {
                Text(verbatim: name)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            } else {
                // 收款碼
                Text("importQRCodeGroup")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                row(item)
            }
        }
        .backupCard()
    }

    private func row(_ item: DeletionCandidate) -> some View {
        Button {
            viewModel.toggleDeletion(item.ref)
        } label: {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                BackupCheckmark(isOn: viewModel.selectedDeletions.contains(item.ref))
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                    Text(verbatim: item.name)
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                    Text(kindKey(item.ref))
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                    if item.localTransactionCount > 0 {
                        // 這台有 %lld 筆交易，刪除後畫面上看不到（30 天內可在「最近刪除」復原）
                        Label {
                            Text("importDeletionHasTransactions \(item.localTransactionCount)")
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var blockedCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            // 這台已有交易，不能刪，只能下架
            Text("importBlockedTitle")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            ForEach(Array(viewModel.blocked.enumerated()), id: \.offset) { _, item in
                Text(verbatim: "\(item.eventName)・\(item.name)")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
            }
        }
        .backupCard()
    }

    private func kindKey(_ ref: MergeItemRef) -> LocalizedStringKey {
        switch ref {
        case .event: return "importKindEvent"          // 整個場次
        case .category: return "importKindCategory"    // 類別
        case .product: return "importKindProduct"      // 商品
        case .bundle: return "importKindBundle"        // 套餐
        case .discount: return "importKindDiscount"    // 折扣
        case .qrCode: return "importKindQRCode"        // 收款碼
        }
    }
}

// MARK: - 這些場次在這台已刪除

struct ImportRestoresStep: View {
    @ObservedObject var viewModel: ImportFlowViewModel

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                        // 這些場次在這台已刪除
                        Text("importRestoresTitle")
                            .font(DesignSystem.Typography.title2)
                        // 要復原嗎？
                        Text("importRestoresHint")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    .foregroundColor(DesignSystem.ColorToken.ink)

                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        ForEach(viewModel.restores, id: \.eventId) { item in
                            row(item)
                        }
                    }
                    .backupCard()
                }
                .padding(DesignSystem.Spacing.md)
            }

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    Task { await viewModel.restoreNone() }
                } label: {
                    // 都不用
                    BackupButtonLabel(title: "importRestoreNone", kind: .secondary)
                }
                Button {
                    Task { await viewModel.restoreSelected() }
                } label: {
                    // 復原勾選的 (%lld)
                    BackupButtonLabel(title: "importRestoreSelected \(viewModel.selectedRestores.count)",
                                      isEnabled: !viewModel.selectedRestores.isEmpty)
                }
                .disabled(viewModel.selectedRestores.isEmpty)
            }
            .buttonStyle(.plain)
            .padding(DesignSystem.Spacing.md)
            .background(DesignSystem.ColorToken.cardSurface)
            .disabled(viewModel.isWorking)
        }
    }

    private func row(_ item: RestoreCandidate) -> some View {
        Button {
            viewModel.toggleRestore(item.eventId)
        } label: {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                BackupCheckmark(isOn: viewModel.selectedRestores.contains(item.eventId))
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xxs) {
                    Text(verbatim: item.eventName)
                        .font(DesignSystem.Typography.body)
                        .foregroundColor(DesignSystem.ColorToken.ink)
                    if item.restoredElsewhere {
                        // 另一台復原了它
                        Text("importRestoreReasonRestored")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                    if item.newTransactionCount > 0 {
                        // 另一台有 %lld 筆新交易
                        Text("importRestoreReasonNewTransactions \(item.newTransactionCount)")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 結果

struct ImportResultStep: View {
    let summary: ImportSummary
    let showsDeviceNameHint: Bool
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                        // 匯入完成
                        Text("importResultTitle")
                            .font(DesignSystem.Typography.title2)
                        // 新增交易 %lld 筆
                        Text("importResultNewTransactions \(summary.newTransactionCount)")
                            .font(DesignSystem.Typography.body)
                        // 新增商品 %lld 個
                        Text("importResultNewProducts \(summary.newProductCount)")
                            .font(DesignSystem.Typography.body)
                    }
                    .foregroundColor(DesignSystem.ColorToken.ink)
                    .backupCard()

                    if !summary.oversold.isEmpty {
                        oversoldCard
                    }
                    if !summary.priceMismatches.isEmpty {
                        priceCard
                    }
                    if showsDeviceNameHint {
                        deviceNameCard
                    }
                }
                .padding(DesignSystem.Spacing.md)
            }

            Button(action: onDone) {
                // 完成
                BackupButtonLabel(title: "commonDone")
            }
            .buttonStyle(.plain)
            .padding(DesignSystem.Spacing.md)
        }
    }

    private var oversoldCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            // 賣超過庫存
            Text("importOversoldTitle")
                .font(DesignSystem.Typography.body).fontWeight(.semibold)
            ForEach(Array(summary.oversold.enumerated()), id: \.offset) { _, item in
                // %1$@・%2$@　超賣 %3$lld 件
                Text("importOversoldRow \(item.eventName) \(item.productName) \(item.count)")
                    .font(DesignSystem.Typography.body)
            }
            // 可能是初始庫存數錯或補貨沒記。到「管理商品」編輯庫存即可修正。
            Text("importOversoldHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .foregroundColor(DesignSystem.ColorToken.ink)
        .backupCard()
    }

    private var priceCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            // 價格跟目前不同
            Text("importPriceTitle")
                .font(DesignSystem.Typography.body).fontWeight(.semibold)
            ForEach(Array(summary.priceMismatches.enumerated()), id: \.offset) { _, item in
                Text(verbatim: Self.priceRow(item))
                    .font(DesignSystem.Typography.body)
            }
            // 另一台收款時用的是舊價格。交易金額照實際收的記錄，報表不會錯；這裡只是讓你知道差多少。
            Text("importPriceHint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .foregroundColor(DesignSystem.ColorToken.ink)
        .backupCard()
    }

    private var deviceNameCard: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            // 這台還沒設定收銀裝置名稱，兩台的交易會分不出是誰收的。
            Text("importDeviceNameHint")
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.ink)
            NavigationLink {
                DeviceNameEditView()
            } label: {
                // 設定名稱
                BackupButtonLabel(title: "importDeviceNameAction", kind: .secondary)
            }
            .buttonStyle(.plain)
        }
        .backupCard()
    }

    /// 「南港・抹茶大福　以 60 元賣出 3 件（目前 70 元，差 30 元）」；差額為負時寫「多收」
    static func priceRow(_ item: PriceMismatch) -> String {
        func number(_ value: Decimal) -> String { MoneyHelper.toEditableString(value, currency: .twd) }
        let sold = number(item.soldPrice)
        let current = number(item.currentPrice)
        if item.difference < 0 {
            let over = number(MoneyHelper.subtract(0, item.difference))
            // %1$@・%2$@　以 %3$@ 元賣出 %4$lld 件（目前 %5$@ 元，多收 %6$@ 元）
            return String.localized("importPriceRowOver \(item.eventName) \(item.productName) \(sold) \(item.quantity) \(current) \(over)")
        }
        // %1$@・%2$@　以 %3$@ 元賣出 %4$lld 件（目前 %5$@ 元，差 %6$@ 元）
        return String.localized("importPriceRowUnder \(item.eventName) \(item.productName) \(sold) \(item.quantity) \(current) \(number(item.difference))")
    }
}

// MARK: - 無法匯入

struct ImportFailedStep: View {
    let error: BackupError
    let onDone: () -> Void

    var body: some View {
        VStack(spacing: DesignSystem.Spacing.lg) {
            Spacer()
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 34))
                .foregroundColor(DesignSystem.ColorToken.muted)
            // 無法匯入
            Text("importFailedTitle")
                .font(DesignSystem.Typography.title2)
                .foregroundColor(DesignSystem.ColorToken.ink)
            Text(verbatim: Self.message(for: error))
                .font(DesignSystem.Typography.body)
                .foregroundColor(DesignSystem.ColorToken.muted)
                .multilineTextAlignment(.center)
            Spacer()
            Button(action: onDone) {
                // 完成
                BackupButtonLabel(title: "commonDone")
            }
            .buttonStyle(.plain)
        }
        .padding(DesignSystem.Spacing.md)
    }

    static func message(for error: BackupError) -> String {
        switch error {
        case .unreadable:
            // 檔案無法讀取
            return String.localized("importErrorUnreadable")
        case .newerFormat:
            // 請更新 App 後再匯入
            return String.localized("importErrorNewerFormat")
        case .eventNotInFile:
            // 檔案裡找不到這個場次，沒有匯入任何資料
            return String.localized("importErrorEventNotInFile")
        case .writeFailed:
            // 匯入失敗，資料沒有變更
            return String.localized("importErrorWriteFailed")
        }
    }
}
