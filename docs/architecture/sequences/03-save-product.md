# 新增／編輯商品

新增：商品與初始庫存（一筆進貨入庫）在同一次存檔完成。編輯：只改商品欄位，庫存不動、不記異動（庫存在商品詳細頁調整，見 `09-adjust-stock.md`）。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant InventoryView
    participant EventWorkspaceView
    participant InventoryProductDetailView
    participant AddNewProductView
    participant AddNewProductViewModel
    participant StockChangeEditor
    participant RepriceReminder
    participant ProductRepository
    participant DB as CoreData
    participant InventoryViewModel
    participant InventoryProductDetailViewModel

    alt 新增
        U->>InventoryView: 按 ＋ → 新增商品
        InventoryView->>EventWorkspaceView: 設定要開的表單
        EventWorkspaceView->>AddNewProductView: 推入商品表單（帶 EventDataSource 的場次、類別、商品、交易索引快照與存檔成功的回呼）
    else 編輯
        U->>InventoryProductDetailView: ⋯ → 編輯
        InventoryProductDetailView->>AddNewProductView: 推入商品表單（帶同一份快照與要編輯的商品）
    end
    U->>AddNewProductView: 填圖片、名稱、類別、價格（新增另填初始庫存），按儲存
    AddNewProductView->>AddNewProductViewModel: save
    AddNewProductViewModel->>AddNewProductViewModel: 同類別同名檢查（比對傳入的商品快照）、驗證欄位（新增的初始庫存要 ≥ 0）
    alt 新增
        AddNewProductViewModel->>StockChangeEditor: change（初始庫存 > 0 記進貨入庫）
        AddNewProductViewModel->>ProductRepository: addProduct(商品, initialChange: 初始庫存異動)
    else 編輯（庫存沿用原值，包含超賣的負數）
        AddNewProductViewModel->>ProductRepository: updateProduct(商品)
    end
    ProductRepository->>DB: 商品（＋初始庫存異動），同一次存檔
    alt 存檔失敗
        ProductRepository-->>AddNewProductViewModel: 失敗
        AddNewProductViewModel-->>U: 「儲存失敗」，留在表單
    else 成功
        AddNewProductViewModel->>RepriceReminder: isNeeded（編輯且單價不同、場次共用中）
        alt 新增
            AddNewProductView->>EventWorkspaceView: 存檔成功回呼，返回管理商品清單
            EventWorkspaceView->>InventoryViewModel: loadData（EventDataSource.reload）
        else 編輯
            AddNewProductView->>InventoryProductDetailView: 存檔成功回呼，返回商品詳細頁
            InventoryProductDetailView->>InventoryProductDetailViewModel: loadData
            InventoryProductDetailView->>InventoryViewModel: loadData（清單同步）
            opt 場次共用中且改了單價
                AddNewProductView->>InventoryProductDetailView: 改價提醒回呼
                InventoryProductDetailView->>InventoryProductDetailViewModel: noteRepriceSaved
                Note over InventoryProductDetailView: 表單關閉、回到詳細頁後才顯示「要重新傳給對方嗎？」（repriceReminderAlert），重新匯出開 ExportEventView
            end
        end
    end
```
