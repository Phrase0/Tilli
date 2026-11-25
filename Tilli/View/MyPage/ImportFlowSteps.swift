//
//  ImportFlowSteps.swift
//  Tilli
//
//  ImportFlowView 各步驟的畫面：選覆蓋或合併（整個 App 只能覆蓋）、結果、無法匯入。
//

import SwiftUI

// MARK: - 選覆蓋或合併

struct ImportChooseModeStep: View {
    @ObservedObject var viewModel: ImportFlowViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                fileCard

                if viewModel.allowsMerge {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        Button {
                            Task { await viewModel.chooseMerge() }
                        } label: {
                            // 合併
                            BackupButtonLabel(title: "importMerge")
                        }
                        .buttonStyle(.plain)
                        // 把檔案裡的新交易加進這台，這台原有的資料都保留；商品、價格等設定以建立這個場次的手機為準。
                        Text("importMergeHint")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.ColorToken.muted)
                    }
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Button {
                        viewModel.requestOverwrite()
                    } label: {
                        // 覆蓋
                        BackupButtonLabel(title: "importOverwrite", kind: .destructive)
                    }
                    .buttonStyle(.plain)
                    Text(verbatim: viewModel.overwriteHint)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                }

                if !viewModel.allowsMerge && !viewModel.isTransferFile {
                    // 要把兩台的交易合在一起？到場次「⋯」→ 匯出這個場次，在另一台合併。
                    Text("importFullMergeHint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.ColorToken.muted)
                        .backupCard()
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
            } else if viewModel.isTransferFile {
                // 換機檔：完成後由這台管理檔案裡的場次與收款碼
                Text("importFileTransfer")
                    .font(DesignSystem.Typography.body).fontWeight(.semibold)
            } else {
                // 整個 App 的備份
                Text("importFileFull")
                    .font(DesignSystem.Typography.body).fontWeight(.semibold)
            }
            // 來自 %1$@・%2$@
            Text("importFileFrom \(viewModel.fileDeviceName) \(viewModel.fileCreatedAtText)")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
            // %lld 個場次・%lld 筆交易
            Text("importFileCounts \(viewModel.fileEventCount) \(viewModel.fileTransactionCount)")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.ColorToken.muted)
        }
        .foregroundColor(DesignSystem.ColorToken.ink)
        .backupCard()
    }
}

// MARK: - 結果

struct ImportResultStep: View {
    let summary: ImportSummary
    /// 「價格跟目前不同」每一列的文字（ViewModel 組好）
    let priceRows: [String]
    /// 合併提示（ViewModel 組好）
    var noticeRows: [String] = []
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

                    if !noticeRows.isEmpty {
                        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                            ForEach(noticeRows, id: \.self) { row in
                                Text(verbatim: row)
                                    .font(DesignSystem.Typography.body)
                            }
                        }
                        .foregroundColor(DesignSystem.ColorToken.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .backupCard()
                    }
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
            ForEach(Array(priceRows.enumerated()), id: \.offset) { _, row in
                Text(verbatim: row)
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
}

// MARK: - 無法匯入

struct ImportFailedStep: View {
    let message: String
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
            Text(verbatim: message)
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
}
