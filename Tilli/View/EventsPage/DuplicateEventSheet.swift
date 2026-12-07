//
//  DuplicateEventSheet.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/5.
//

import SwiftUI

/// 場次 ⋯ →「複製」的視窗：新場次名稱、日期類型與日期
struct DuplicateEventSheet: View {
    @ObservedObject var viewModel: DuplicateEventViewModel
    /// 送出複製後呼叫（場次頁重新載入列表）
    var onDuplicated: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField("eventsDuplicateNameLabel", text: $viewModel.name)
                    .onChange(of: viewModel.name) {
                        viewModel.nameChanged()
                    }

                Section {
                    Picker("eventsDuplicateTypeLabel", selection: $viewModel.dateType) {
                        Text("eventsDateTypeSingle").tag(EventDateType.single)
                        Text("eventsDateTypeMulti").tag(EventDateType.multi)
                        Text("eventsDateTypePermanent").tag(EventDateType.permanent)
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

                Section {
                    switch viewModel.dateType {
                    case .single:
                        DatePicker("eventsDuplicateDate", selection: $viewModel.startDate, displayedComponents: .date)

                    case .multi:
                        DatePicker("eventsDuplicateStartDate", selection: $viewModel.startDate, displayedComponents: .date)

                        DatePicker(
                            "eventsDuplicateEndDate",
                            selection: $viewModel.endDate,
                            in: viewModel.endDateRange,
                            displayedComponents: .date
                        )

                        HStack {
                            Image(systemName: "info.circle")
                                .foregroundColor(DesignSystem.ColorToken.muted)
                                .font(DesignSystem.Typography.caption)
                            Text("eventsDuplicateMultiDayLimit")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }

                    case .permanent:
                        DatePicker("eventsDuplicateStartDate", selection: $viewModel.startDate, displayedComponents: .date)

                        HStack {
                            Image(systemName: "infinity")
                                .foregroundColor(DesignSystem.ColorToken.muted)
                            Text("eventsDuplicatePermanentHint")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.ColorToken.muted)
                        }
                    }
                }
            }
            .navigationTitle("eventsDuplicateTitle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("commonCancel") {
                        viewModel.cancel()
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("commonConfirm") {
                        if viewModel.confirm() {
                            onDuplicated()
                        }
                    }
                    .disabled(viewModel.isConfirmDisabled)
                }
            }
        }
        // 無法複製場次
        .alert("eventsDuplicateRejectedTitle", isPresented: $viewModel.showRejectedAlert) {
            Button("commonConfirm", role: .cancel) {}
        } message: {
            // 多日場次最多 31 天，請調整日期。
            Text("eventsDuplicateRejectedMessage")
        }
        .presentationDetents([.fraction(0.55)])
    }
}
