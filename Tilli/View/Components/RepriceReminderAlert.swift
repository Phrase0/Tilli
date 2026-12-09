//
//  RepriceReminderAlert.swift
//  Tilli
//
//  Created by Peiyun on 2026/12/7.
//
//  共用中場次的改價提醒：「要現在重新傳給對方嗎？」＋「重新匯出」打開的匯出畫面。
//  場次工作區、商品詳細頁、套餐詳細頁共用（提醒在表單關閉後回到的那一頁顯示；規則見 `RepriceReminder`）。
//

import SwiftUI

extension View {
    /// `isPresented` 由該頁的 ViewModel 持有；匯出畫面讀 `dataSource` 的最新場次與收款碼
    func repriceReminderAlert(isPresented: Binding<Bool>, dataSource: EventDataSource) -> some View {
        modifier(RepriceReminderAlert(isPresented: isPresented, dataSource: dataSource))
    }
}

private struct RepriceReminderAlert: ViewModifier {
    @Binding var isPresented: Bool
    @ObservedObject var dataSource: EventDataSource
    /// 「重新匯出」打開的匯出畫面
    @State private var reexportingEvent: EventModel?

    func body(content: Content) -> some View {
        content
            // 這個場次已和其他手機共用，對方手機上還是舊資訊。要現在重新傳給對方嗎？
            .alert("repriceReminderMessage", isPresented: $isPresented) {
                // 重新匯出
                Button("repriceReminderExport") { reexportingEvent = dataSource.event }
                // 稍後
                Button("repriceReminderLater", role: .cancel) { }
            }
            .sheet(item: $reexportingEvent) { event in
                ExportEventView(event: event, qrCodes: dataSource.exportableQRCodes)
            }
    }
}
