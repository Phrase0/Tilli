//
//  RepriceReminder.swift
//  Tilli
//
//  共用中場次的改價提醒規則（唯一實作）：匯出或匯入過、還沒結束的場次，改了會影響收款金額的設定時，
//  提醒使用者重新傳給對方。場次設定（折扣、刪類別）、商品表單、套餐表單、管理商品清單（刪除套餐、
//  刪除商品影響到套餐／組合）共用。組合在結帳時自動套用，所以組合的品項、件數、新增組合也算。
//  下架／上架、新增商品或套餐、沒影響套餐的刪除不算（兩台能賣的東西不同，不是改價）。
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

    /// 場次共用中，且：新增組合，或編輯既有套餐／組合時價格、品項（不看順序）、組合件數有一項不同。
    /// 新增套餐、改名、改圖不算。
    static func isNeeded(original: BundleModel?, saved: BundleModel,
                         eventIsShared: @autoclosure () -> Bool) -> Bool {
        let changesAmount: Bool
        if let original {
            changesAmount = saved.price != original.price
                || Set(saved.productIds) != Set(original.productIds)
                || saved.mode != original.mode
        } else {
            changesAmount = saved.kind == .chooseAny
        }
        guard changesAmount else { return false }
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

    /// 刪除商品或類別影響到套餐／組合（一併刪除，或組合少了品項），並且場次共用中。
    /// 沒有影響時不讀共用狀態。
    static func isNeeded(afterDeleting impact: BundleDeletionImpact,
                         eventIsShared: @autoclosure () -> Bool) -> Bool {
        guard !impact.isEmpty else { return false }
        return eventIsShared()
    }

    /// 刪除套餐／組合一定改變收款金額：場次共用中就提醒。
    static func isNeededAfterDeletingBundle(eventIsShared: Bool) -> Bool {
        eventIsShared
    }
}
