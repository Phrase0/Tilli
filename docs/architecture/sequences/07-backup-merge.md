# 備份與合併匯入

擁有者「匯出這個場次」→ 用 LINE／AirDrop 傳給另一台 → 另一台點開 `.tilli` → 選合併 →
刪除確認清單、復原清單（都在寫入前決定，取消就不寫）→ 先備份目前資料 → 一次存檔寫入 → 結果畫面。
覆蓋（整個 App 或單一場次）走同一個視窗：確認視窗後呼叫 `BackupImporter.overwrite`／`overwriteEvent`。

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
    participant BackupMerger
    participant BackupStore
    participant BackupImporter
    participant AutoBackupScheduler
    participant DB as CoreData

    A->>ExportEventView: 場次 ⋯ → 匯出這個場次，勾選收款碼，按「匯出」
    ExportEventView->>ExportEventViewModel: makeFile()
    ExportEventViewModel->>BackupExporter: snapshot(scope: .event(id), qrCodeIds)
    BackupExporter->>DB: 讀場次、類別、商品、全部流水帳、勾選的收款碼
    ExportEventViewModel->>BackupCodec: 背景 encode → 暫存檔 Tilli-<場次>-yyyyMMdd.tilli
    ExportEventView-->>A: 分享面板（LINE、AirDrop…）
    A->>ExportEventView: 分享完成
    ExportEventView->>ExportEventViewModel: shareFinished(completed: true)
    ExportEventViewModel->>SharedEventRegistry: markShared(eventId, now)（取消分享不記）
    A-->>B: 傳送 .tilli

    B->>TilliApp: 點開檔案（冷啟動也可）
    TilliApp->>OpenedFileViewModel: onOpenURL → open(url)：背景 security-scoped 讀檔（顯示忙碌中）
    OpenedFileViewModel->>BackupCodec: 背景 decode → ImportFileRequest（快照或錯誤）
    TilliApp->>ImportFlowView: 開啟匯入視窗
    ImportFlowView->>ImportFlowViewModel: init(decoded)（壞檔／格式太新 → 顯示錯誤，不寫入）
    B->>ImportFlowView: 選「合併」
    ImportFlowViewModel->>BackupExporter: snapshot(.full)（這台目前的資料）
    ImportFlowViewModel->>BackupMerger: propose(local, incoming)
    opt 另一台刪除、這台還在
        ImportFlowView-->>B: 「另一台刪除了這些資料」清單
        B->>ImportFlowView: 全部保留／刪除勾選的
    end
    opt 這台已刪除的場次有新交易或被另一台復原
        ImportFlowView-->>B: 「這些場次在這台已刪除」清單
        B->>ImportFlowView: 復原勾選的／都不用
    end
    Note over ImportFlowView: 任何一步取消 → 什麼都不寫
    ImportFlowViewModel->>BackupStore: 還原前備份（主執行緒讀資料、背景編碼寫檔；本機，自動備份打開時也寫 iCloud）
    ImportFlowViewModel->>BackupMerger: resolve(proposal, decision)
    ImportFlowViewModel->>BackupImporter: applyMerge(result)
    BackupImporter->>DB: upsert、刪除／復原（SoftDeleteOps）、重算庫存，一次存檔（失敗 rollback）
    BackupImporter->>SharedEventRegistry: markShared（單一場次檔）
    BackupImporter->>AutoBackupScheduler: recordLocalDataChange(now)（下次自動備份會包含匯入的資料）
    BackupImporter-->>ImportFlowViewModel: MergeReport（超賣、價格不同）
    Note over BackupImporter: 發 localDataDidChange → 場次列表、工作區、收款碼、個人資料重新載入
    ImportFlowView-->>B: 結果：新增交易／商品數、賣超過庫存、價格跟目前不同
```
