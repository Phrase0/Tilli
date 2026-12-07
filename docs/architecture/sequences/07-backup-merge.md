# 備份與合併匯入

擁有者「匯出這個場次」→ 用 AirDrop 傳給另一台 → 另一台點開 `.tilli` → 選合併 →
先備份目前資料（`PreRestoreBackup`）→ 一次存檔寫入 → 結果畫面。合併沒有確認清單：場次設定整份跟著擁有者（`BackupMerger.adoptsIncoming`；管理權固定，擁有者不會因為合併改變），
交易等流水帳取聯集（spec §9.3）。整個 App 的檔案只能覆蓋：確認視窗後呼叫 `BackupImporter.overwrite`；
整個 App 只能還原到同一個 Apple ID 的手機（`RestoreCheck`），還原後這台的裝置 ID 換成備份裡的（`DeviceIdentity.adopt`）。
單一場次檔也可以覆蓋（`overwriteEvent`）。單一場次檔的場次在這台已永久刪除（`EventPurge` 留的刪除紀錄）時，選合併或覆蓋都先問
「這個場次已永久刪除」：「重新匯入」只用檔案內容重建、拿掉刪除紀錄、擁有者照檔案；「不要」關閉、不寫入（下次匯入同一個檔案還會問）。
整個 App 覆蓋時，刪除紀錄以備份為準。

```mermaid
sequenceDiagram
    actor A as 擁有者
    participant ExportEventView
    participant ExportEventViewModel
    participant BackupExporter
    participant SharedEventRegistry
    actor B as 另一台
    participant TilliApp
    participant OpenedFileViewModel
    participant ImportFlowView
    participant ImportFlowViewModel
    participant BackupCodec
    participant PreRestoreBackup
    participant BackupStore
    participant BackupImporter
    participant BackupMerger
    participant DB as CoreData

    A->>ExportEventView: 場次 ⋯ → 匯出這個場次，勾選收款碼，按「匯出」
    ExportEventView->>ExportEventViewModel: makeFile()
    Note over ExportEventViewModel: 還沒設定收銀裝置名稱 → 先填（沒填不能匯出）
    ExportEventViewModel->>BackupExporter: snapshot(scope: .event(id), qrCodeIds)
    BackupExporter->>DB: 讀場次、類別、商品、套餐（照片在 record 內）、全部流水帳、勾選的收款碼（帶擁有者、這台的裝置 ID）
    ExportEventViewModel->>BackupCodec: 背景 encode → 暫存檔 Tilli-<場次>-yyyyMMdd_HHmmss.tilli
    ExportEventView-->>A: 分享面板（AirDrop、存到檔案…）
    A->>ExportEventView: 分享完成
    ExportEventView->>ExportEventViewModel: shareFinished(completed: true)
    ExportEventViewModel->>SharedEventRegistry: markShared(eventId, now)（取消分享不記）
    A-->>B: 傳送 .tilli

    B->>TilliApp: 點開檔案（冷啟動也可）
    TilliApp->>OpenedFileViewModel: onOpenURL → open(url)：背景 security-scoped 讀檔（顯示忙碌中）
    OpenedFileViewModel->>BackupCodec: 背景 decode → ImportFileRequest（快照或錯誤）
    TilliApp->>ImportFlowView: 開啟匯入視窗
    ImportFlowView->>ImportFlowViewModel: init(decoded)（壞檔、舊格式或格式太新 → 顯示錯誤，不寫入）
    Note over ImportFlowView: 還沒設定收銀裝置名稱 → 先填（沒填不能匯入）
    B->>ImportFlowView: 選「合併」（只有單一場次檔有這個選項）
    ImportFlowViewModel->>BackupImporter: isPurged(eventId)
    opt 這台已永久刪除這個場次
        ImportFlowView-->>B: 「這個場次已永久刪除」：重新匯入／不要
        Note over ImportFlowViewModel: 「不要」→ declineReimport，關閉、不寫入；「重新匯入」→ confirmReimport，下面的 mergeEvent 帶 reimportPurged
    end
    ImportFlowViewModel->>PreRestoreBackup: write(at:protecting:)
    PreRestoreBackup->>BackupExporter: snapshot(scope: .full)（主執行緒讀資料）
    PreRestoreBackup->>BackupStore: 背景編碼寫檔、留 7 份（只寫本機）；記下檔名（AutoBackupSettings）
    ImportFlowViewModel->>BackupImporter: mergeEvent(snapshot, eventId)
    Note over BackupImporter: 已永久刪除且沒帶 reimportPurged → throw eventPurged、不寫入；帶了 → 拿掉刪除紀錄（EventPurge.removeRecord）
    BackupImporter->>BackupMerger: adoptsIncoming(這台的擁有者, 檔案的擁有者, 匯出那台)
    BackupImporter->>DB: 採用檔案 → 寫場次設定（套餐整份換成檔案的；擁有者不變，保留這台排過的順序）；否則只補缺的；流水帳取聯集；收款碼照 §9.3b；重算庫存；一次存檔（失敗 rollback）
    BackupImporter->>SharedEventRegistry: markShared
    BackupImporter-->>ImportFlowViewModel: MergeReport（新增筆數、超賣、價格不同、場次已刪除提示）
    Note over BackupImporter: 發 localDataDidChange → 場次列表、工作區、收款碼、個人資料重新載入
    ImportFlowView-->>B: 結果：新增交易／商品數、場次已刪除提示、賣超過庫存、價格跟目前不同
```
