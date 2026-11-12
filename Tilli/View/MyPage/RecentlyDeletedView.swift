//
//  RecentlyDeletedView.swift
//  Tilli
//
//  最近刪除的場次清單，可復原。會員功能，權限檢查於第 4 批加入。
//

import SwiftUI

struct RecentlyDeletedView: View {

    @EnvironmentObject private var eventRepository: EventRepository
    @StateObject private var viewModel = RecentlyDeletedViewModel()

    var body: some View {
        Group {
            if viewModel.rows.isEmpty {
                Text("recentlyDeletedEmpty")
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: DesignSystem.Spacing.sm) {
                        ForEach(viewModel.rows) { row in
                            rowView(row)
                        }
                    }
                    .padding(DesignSystem.Spacing.md)
                }
            }
        }
        .background(DesignSystem.ColorToken.paper)
        .navigationTitle(String.localized("recentlyDeletedTitle"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { viewModel.load(using: eventRepository) }
    }

    private func rowView(_ row: RecentlyDeletedViewModel.Row) -> some View {
        HStack(spacing: DesignSystem.Spacing.md) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs / 2) {
                Text(verbatim: row.title)
                    .font(DesignSystem.Typography.body)
                    .foregroundColor(DesignSystem.ColorToken.ink)
                Text(verbatim: row.dateText)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(String.localized("recentlyDeletedDeletedAt \(row.deletedAtText)"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
                Text(String.localized("recentlyDeletedDaysLeft \(row.daysLeft)"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.ColorToken.muted)
            }
            Spacer()
            Button(String.localized("recentlyDeletedRestore")) {
                viewModel.restore(row.id, using: eventRepository)
            }
        }
        .padding(DesignSystem.Spacing.md)
        .background(DesignSystem.ColorToken.cardSurface)
        .cornerRadius(DesignSystem.Radius.md)
    }
}
