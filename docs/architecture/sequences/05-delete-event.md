# 刪除場次（軟刪除）

場次、同 `eventId` 尚未刪除的類別與商品只標 `deletedAt`（類別、商品另標 `deletedWithEvent`），不從資料庫移除。
交易、作廢紀錄、庫存異動、商品圖片與套餐照片檔都不動（照片檔與圖片保留 30 天，之後由啟動清理處理）；
有交易的場次也可以刪。所有畫面與報表查詢排除 `deletedAt != nil` 的資料。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant EventsView
    participant EventsViewModel
    participant EventRepository
    participant SoftDeleteOps
    participant DB as CoreData

    U->>EventsView: 刪除（單筆，或批次選取）並確認
    EventsView->>EventsViewModel: deleteEvent／deleteSelectedEvents
    loop 每個選取的場次
        EventsViewModel->>EventRepository: deleteEvent(id)
        EventRepository->>SoftDeleteOps: deleteEvent(id, now)
        SoftDeleteOps->>DB: fetchCategories／fetchProductEntities(forEventId)：依 eventId 找未刪除的類別與商品
        SoftDeleteOps->>DB: 場次、這些類別與商品標 deletedAt
        Note right of DB: 交易、作廢紀錄、庫存異動、圖片都不動
        EventRepository->>DB: 存檔
    end
    EventsViewModel->>EventRepository: load()：fetchEvents 重新讀場次
    EventsViewModel->>EventsViewModel: 算好各場次交易摘要，更新 events／summaries
    EventsViewModel-->>EventsView: @Published 更新列表（已刪除的不出現）
```
