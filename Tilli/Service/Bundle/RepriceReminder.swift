//
//  RepriceReminder.swift
//  Tilli
//
//  共用中場次的改價提醒規則（唯一實作）：匯出或匯入過、還沒結束的場次，改了會影響收款金額的設定時，
//  提醒使用者重新傳給對方。場次設定、商品表單、套餐表單、管理商品清單（刪除套餐、刪除商品連帶刪掉套餐）共用。
//
//  「場次是否共用中」由呼叫端經 `SharedEventRegistry.isShared` 讀好傳入（只在有改價時才讀）。
//

import Foundation

enum RepriceReminder {

    /// 編輯既有商品且單價與原本不同，並且場次共用中。新增商品、改名、改圖、調庫存都不算。
    static func isNeeded(original: ProductModel?, saved: ProductModel,
                         eventIsShared: @autoclosure () -> Bool) -> Bool {
        guard let original, saved.price != original.price else { return false }
        return eventIsShared()
    }

    /// 編輯既有套餐／組合且價格與原本不同，並且場次共用中。新增、改名、改圖不算。
    static func isNeeded(original: BundleModel?, saved: BundleModel,
                         eventIsShared: @autoclosure () -> Bool) -> Bool {
        guard let original, saved.price != original.price else { return false }
        return eventIsShared()
    }

    /// 編輯既有場次且折扣（類型＋數值，不看順序）與原本不同，並且場次共用中。
    /// 共用中以存檔後的場次判斷（結束日期可能在同一次存檔改過），由呼叫端傳入。
    static func isNeeded(original: EventModel?, saved: EventModel,
                         eventIsShared: @autoclosure () -> Bool) -> Bool {
        guard let original else { return false }
        func signature(_ list: [DiscountModel]) -> Set<String> {
            Set(list.map { "\($0.type)-\($0.value)" })
        }
        guard signature(original.discounts) != signature(saved.discounts) else { return false }
        return eventIsShared()
    }

    /// 刪除套餐／組合一定改變收款金額：場次共用中就提醒。
    static func isNeededAfterDeletingBundle(eventIsShared: Bool) -> Bool {
        eventIsShared
    }
}
