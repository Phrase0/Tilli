# 永久刪除場次（硬刪除）

「最近刪除」手動永久刪除（勾選後「刪除」或「全部刪除」，先確認），以及刪除滿 30 天的場次（每次啟動時自動、不另外提醒），
都把場次與底下的類別、商品、套餐、交易、作廢紀錄、庫存異動從資料庫移除，只留一筆刪除紀錄（`CDPurgedEventEntity`：場次 id＋時間）。
在背景 context 執行（資料多時不卡畫面），所有場次一次存檔，失敗就全部撤回；畫面用的 context 自動合併結果。場次列表不重新載入（本來就不含已刪除的場次），手動刪除後只重新列出「最近刪除」。存檔成功後清掉這台 UserDefaults 裡這些場次的紀錄（上次用的收款碼、共用中、自己排過順序）。
之後匯入同一個場次的單一場次檔會先問要不要重新匯入（見 07-backup-merge）；整個 App 的備份帶著刪除紀錄，還原時以備份為準。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant RecentlyDeletedView
    participant RecentlyDeletedViewModel
    participant TilliApp
    participant EventRepository
    participant EventPurge
    participant DB as CoreData

    alt 手動永久刪除
        U->>RecentlyDeletedView: 選取場次 →「刪除」／「全部刪除」→ 確認
        RecentlyDeletedView->>RecentlyDeletedViewModel: confirmPendingAction
        RecentlyDeletedViewModel->>EventRepository: permanentlyDeleteEvents(ids, now)（只處理已刪除的場次）
    else 刪除滿 30 天
        TilliApp->>EventRepository: purgeExpiredDeletedEvents()（啟動時 .task）
        EventRepository->>EventRepository: RecentlyDeleted.isExpired 篩出滿 30 天的
    end
    Note over EventRepository,DB: 以下在背景 context（newBackgroundContext）執行
    loop 每個場次
        EventRepository->>EventPurge: purge(id, at: now)
        EventPurge->>DB: eventObjects：場次＋同 eventId 的類別、商品、套餐、交易、作廢、庫存異動 → 全部刪除
        EventPurge->>DB: 寫 CDPurgedEventEntity（已有就不重寫）
    end
    EventRepository->>DB: 存檔一次（查詢或存檔失敗 → rollback，一個都不刪）
    EventRepository->>EventPurge: clearLocalRecords(ids)：清 UserDefaults 的場次紀錄
    opt 手動永久刪除
        RecentlyDeletedViewModel->>EventRepository: fetchRecentlyDeletedEvents 重新列出
    end
```
