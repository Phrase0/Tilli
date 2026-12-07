# 刪除場次（軟刪除）

場次、同 `eventId` 尚未刪除的類別、商品與套餐只標 `deletedAt`（類別、商品、套餐另標 `deletedWithEvent`），不從資料庫移除。
交易、作廢紀錄、庫存異動、商品圖片與套餐照片都不動（未滿 30 天可在「最近刪除」復原；滿 30 天或手動永久刪除見 08-permanent-delete）；
有交易的場次也可以刪。所有畫面與報表查詢排除 `deletedAt != nil` 的資料。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant EventsView
    participant EventsViewModel
    participant EventRepository
    participant TransactionRepository
    participant SoftDeleteOps
    participant DB as CoreData

    U->>EventsView: 刪除（單筆，或批次選取）並確認
    alt 單筆
        EventsView->>EventsViewModel: deleteEvent
        EventsViewModel->>EventRepository: deleteEvent(id)
    else 批次
        EventsView->>EventsViewModel: deleteSelectedEvents
        EventsViewModel->>EventRepository: deleteEvents(選取的 id)
    end
    loop 每個要刪的場次
        EventRepository->>SoftDeleteOps: deleteEvent(id, now)
        SoftDeleteOps->>DB: fetchCategories／fetchProductEntities／fetchBundleEntities(forEventId)：依 eventId 找未刪除的類別、商品、套餐
        SoftDeleteOps->>DB: 場次、這些類別、商品與套餐標 deletedAt（子項目另標 deletedWithEvent）
        Note right of DB: 交易、作廢紀錄、庫存異動、圖片都不動
    end
    EventRepository->>DB: 存檔一次（任何一個刪不了或存檔失敗 → rollback，一個都不刪）
    EventsViewModel->>EventsViewModel: load()
    EventsViewModel->>EventRepository: fetchEvents 重新讀場次
    EventsViewModel->>TransactionRepository: effectiveSummaries(所有場次)：交易與作廢紀錄各查一次（查詢失敗記錄後每個場次都是 0 筆、0 元）
    EventsViewModel->>EventsViewModel: 更新 events／summaries
    EventsViewModel-->>EventsView: @Published 更新列表（已刪除的不出現）
```
