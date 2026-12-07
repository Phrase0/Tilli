# App 啟動

沒有登入流程：啟動時設定 Firebase（Analytics、Crashlytics）、開始同步 iCloud 鍵值儲存的帳號代碼（`AccountIdentity.startSync`），建立各 Repository 與寫入元件放進 environment，
然後直接顯示場次列表。Debug 建置在 `TilliApp.seedSampleData` 打開、且不是跑測試時，匯入「【範例】」假資料（`SampleDataSeeder`，已有就略過）。App 進背景時執行自動備份（`AutoBackupScheduler`，見 `docs/features/backup.html`）。根畫面出現時另外清理圖片：刪除滿 30 天的場次，其商品圖片與套餐照片（`imageData`）會被清掉（文字資料保留）。個人資料存在本機，進「我的」頁才由 `ProfileEditViewModel` 讀取。

```mermaid
sequenceDiagram
    participant App as TilliApp
    participant FB as Firebase
    participant RootTabView
    participant EventsView
    participant Repo as EventRepository

    App->>FB: FirebaseApp.configure()
    App->>App: AccountIdentity.startSync()
    App->>App: 建立各 Repository，放進 environment
    App->>RootTabView: 顯示根畫面（套用語言與深色模式）
    RootTabView->>EventsView: 直接顯示場次列表
    App->>Repo: purgeExpiredDeletedImages()（.task）
    opt Debug 建置、seedSampleData 打開、不是跑測試
        App->>App: SampleDataSeeder.seedIfNeeded（.task）
    end
```
