# 作廢交易

交易明細頁作廢一筆交易。交易本身不改不刪，另外新增一筆作廢紀錄（`CDTransactionVoidEntity`）；
選「回流」時再新增「作廢回流」庫存異動並加回庫存。三者同一次存檔。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant TransactionDetailView
    participant VoidTransactionView
    participant VoidTransactionViewModel
    participant VoidRecorder
    participant LedgerWriter
    participant DB as CoreData

    U->>TransactionDetailView: 按「作廢交易」
    Note over TransactionDetailView: 非會員：先看廣告（見「看廣告」），看完直接打開作廢視窗；沒看完就不打開
    TransactionDetailView->>VoidTransactionView: 打開作廢視窗
    U->>VoidTransactionView: 選原因、選回流與否、按「作廢」並確認
    VoidTransactionView->>VoidTransactionViewModel: performVoid
    opt 現在不能用作廢（會員在視窗開著時到期）
        VoidTransactionViewModel-->>U: membershipRequired：付費牆，什麼都不寫，填好的內容保留
    end
    VoidTransactionViewModel->>VoidTransactionViewModel: EventDataSource.reload（作廢判斷與目前庫存用最新資料）
    VoidTransactionViewModel->>VoidRecorder: makeRecord
    alt 已作廢、沒選原因或回流
        VoidRecorder-->>VoidTransactionViewModel: 拒絕
        VoidTransactionViewModel-->>VoidTransactionView: rejected（什麼都不寫）
        VoidTransactionView->>TransactionDetailView: 關閉視窗，明細頁重新讀取
    else 可以作廢
        VoidTransactionViewModel->>VoidRecorder: stockUpdates（回流後各商品庫存）
        alt 沒有寫入點（沒注入 LedgerWriter）
            VoidTransactionViewModel-->>U: voidFailed：「作廢失敗」，留在視窗（不呼叫 LedgerWriter）
        else 有寫入點
            VoidTransactionViewModel->>LedgerWriter: recordVoid(作廢紀錄, 庫存)
            LedgerWriter->>DB: 確認沒有重複作廢；作廢紀錄＋回流異動＋庫存，同一次存檔（作廢紀錄與異動都記下 DeviceName.current()；回流異動帶 voidId）
            alt 已有作廢紀錄或存檔失敗
                LedgerWriter-->>VoidTransactionViewModel: false
                VoidTransactionViewModel-->>U: voidFailed：「作廢失敗」，留在視窗
            else 成功
                LedgerWriter-->>VoidTransactionViewModel: true
                Note over VoidTransactionViewModel: 用掉看廣告得到的那一次（會員沒有作用）
                VoidTransactionViewModel->>VoidTransactionViewModel: EventDataSource.reload
                VoidTransactionView->>TransactionDetailView: 關閉視窗
                TransactionDetailView->>TransactionDetailView: refreshVoidState，顯示作廢卡片
            end
        end
    end
```
