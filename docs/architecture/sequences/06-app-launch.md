# App 啟動

沒有登入流程：啟動時只設定 Firebase（Analytics、Crashlytics），建立各 Repository 放進 environment，
然後直接顯示場次列表。根畫面出現時另外清理圖片：刪除滿 30 天的場次，其商品圖片與套餐照片（`imageData`）會被清掉（文字資料保留）。個人資料存在本機，進「我的」頁才由 `ProfileEditViewModel` 讀取。

```mermaid
sequenceDiagram
    participant App as TilliApp
    participant FB as Firebase
    participant RootTabView
    participant EventsView
    participant Repo as EventRepository

    App->>FB: FirebaseApp.configure()
    App->>App: 建立各 Repository，放進 environment
    App->>RootTabView: 顯示根畫面（套用語言與深色模式）
    RootTabView->>EventsView: 直接顯示場次列表
    App->>Repo: purgeExpiredDeletedImages()（.task）
```
