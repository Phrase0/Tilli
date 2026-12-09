# 調整庫存

商品詳細頁的「調整庫存」頁（整頁 sheet）：增減數量或盤點實際數量。庫存與一筆異動經 `ProductRepository.updateProduct(_:productModel:stockChange:)` 同一次存檔，沒有只寫異動或只改庫存的 API。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant InventoryProductDetailView
    participant StockAdjustmentView
    participant StockAdjustmentViewModel
    participant StockAdjustmentEditor
    participant ProductRepository
    participant DB as CoreData
    participant InventoryProductDetailViewModel
    participant InventoryViewModel

    U->>InventoryProductDetailView: 調整庫存（只有這台的場次）
    InventoryProductDetailView->>StockAdjustmentView: 打開調整庫存頁（帶目前的商品）
    U->>StockAdjustmentView: 選模式，用數字鍵盤打件數（± 切換增加／減少）或實際數量
    StockAdjustmentView->>StockAdjustmentEditor: setMode／appendDigit／deleteLastDigit／toggleSign
    StockAdjustmentEditor->>StockAdjustmentEditor: 第一個數字鍵取代原本的數字；算變化量；正負改變時原因改成可選清單的第一個
    U->>StockAdjustmentView: 選原因（方向不符的灰掉不能按；其他調整要填原因）
    StockAdjustmentView->>StockAdjustmentEditor: selectReason
    U->>StockAdjustmentView: 儲存（canSave：變化量 ≠ 0、調整後 ≥ 0 且不超過 9 位數、原因可選）
    StockAdjustmentView->>StockAdjustmentViewModel: save
    StockAdjustmentViewModel->>StockAdjustmentEditor: change（變化量、原因、自訂原因只在其他調整時帶）
    StockAdjustmentViewModel->>ProductRepository: updateProduct(商品（庫存 = 原庫存＋變化量）, stockChange: 異動)
    ProductRepository->>ProductRepository: 守衛：場次要是這台的（isEditable）
    ProductRepository->>DB: 商品＋一筆異動，同一次存檔
    alt 存檔失敗
        ProductRepository-->>StockAdjustmentViewModel: 失敗
        StockAdjustmentViewModel-->>U: 「儲存失敗」，留在調整庫存頁
    else 成功
        StockAdjustmentView->>InventoryProductDetailView: 存檔成功回呼，關閉調整庫存頁
        InventoryProductDetailView->>InventoryProductDetailViewModel: loadData（EventDataSource.reload，重算異動紀錄）
        InventoryProductDetailView->>InventoryViewModel: loadData（清單的庫存徽章同步）
    end
```
