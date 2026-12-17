# App 啟動

沒有登入流程：啟動時設定 Firebase（Analytics、Crashlytics）、開始同步 iCloud 鍵值儲存的帳號代碼（`AccountIdentity.startSync`），建立各 Repository 與寫入元件放進 environment，
然後直接顯示場次列表。Debug 建置在 `TilliApp.seedSampleData` 打開、且不是跑測試時，匯入「【範例】」假資料（`SampleDataSeeder`，已有就略過）。App 進背景時執行自動備份（`AutoBackupScheduler`，見 `docs/html/features/backup.html`）。根畫面出現時另外在背景把刪除滿 30 天的場次永久刪除（硬刪除場次與底下所有資料，只留刪除紀錄，不另外提醒；見 08-permanent-delete）。會員狀態由 `MembershipStore` 先用記住的到期日，再讀 App Store 的訂閱（不是跑測試時）；之後每次回到前景重讀一次。

```mermaid
sequenceDiagram
    participant App as TilliApp
    participant FB as Firebase
    participant RootTabView
    participant EventsView
    participant Repo as EventRepository
    participant Member as MembershipStore

    App->>FB: FirebaseApp.configure()
    App->>App: AccountIdentity.startSync()
    App->>App: 建立各 Repository，放進 environment
    App->>RootTabView: 顯示根畫面（套用語言與深色模式）
    RootTabView->>EventsView: 直接顯示場次列表
    App->>Repo: purgeExpiredDeletedEvents()（.task，背景 context）
    opt 不是跑測試
        App->>Member: start()（.task）：監聽訂閱變動、讀狀態、讀方案
    end
    opt Debug 建置、seedSampleData 打開、不是跑測試
        App->>App: SampleDataSeeder.seedIfNeeded（.task）
    end
```
