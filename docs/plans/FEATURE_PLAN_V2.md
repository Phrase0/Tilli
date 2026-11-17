# Tilli 功能規劃 v2：只做本機、會員、上架準備

> 建立日期：2026-11-05　最後更新：2026-11-06
> 前一輪：`FEATURE_PLAN_V1.md`（第 0–7 批全部完成，遺留項目見 §2）
>
> 📐 **資料結構以 `ARCHITECTURE.md` 為準。**

> **前提：App 尚未上架、沒有真實使用者。** 不需資料遷移，可直接刪 App 重裝。
> CoreData 結構本輪**不凍結**，之後仍可能增減欄位。

> 🔀 **本計畫跨多個 feature 分支**，每批開工前要確認目前在哪個分支、是否需要切換（見 §3 表格的「分支」欄）。

---

## 目錄

1. 決策：V1 只做本機，雲端延後
2. V1 遺留項目
3. 執行順序（各批次）
4. 待確認事項
5. 版本記錄

---

## 1. 決策：V1 只做本機，雲端延後（2026-11-05）

| 項目 | 決策 | 理由 |
|------|------|------|
| 雲端同步（Firestore） | **移除程式碼，保留欄位** | 市集常沒有網路；`SYNC_ARCHITECTURE_V2.md` 本來就不做多台同時使用，剩下的「換機」「iPhone→iPad 匯入」用本機檔案也做得到。日後仍可能接 Firebase，所以 CoreData 欄位與登記表都留著 |
| 登入（Firebase Auth、Google、Apple） | **移除** | 沒有雲端資料就不需要帳號；也就不必提供刪除帳號、維護 `functions/` 和 Apple 憑證 |
| 會員判斷 | **StoreKit 2 訂閱**（綁 Apple ID） | 換機、在 iPad 上一樣認得，不需要自己的帳號系統 |
| 換機 | iOS「快速開始」／iCloud 整機備份（系統本來就會搬 App 資料）＋ Tilli 備份檔 | 不需要伺服器 |
| iPhone → iPad 匯入 | Tilli 備份檔匯出 → AirDrop／檔案 → 匯入（覆蓋或合併） | 合併規則沿用 `SYNC_ARCHITECTURE_V2.md` §3：流水帳取聯集、文件依 `updatedAt` 新者為準 |
| 裝置遺失、從沒手動備份 | 自動備份到 iCloud Drive | 雲端唯一的硬理由，用 iCloud Drive 補掉大半 |
| 當機回報與使用統計 | **保留 Firebase：Crashlytics ＋ Analytics**（2026-11-06 決定留 Analytics） | 上架後需要知道哪裡當機、當機前做了什麼；和同步無關 |
| Android | 目前不做 | 之後真的要做，再把同一套合併規則接到 Firestore（見下方「保險」） |

### 之後再接雲端的保險（本輪必須做到）

只要以下四點成立，日後接 Firebase 就只是把「備份檔」換成「Firestore」當傳輸管道，合併規則不變。這四點也正是「備份檔合併匯入」本來就需要的：

1. 每個 entity 都有穩定的 id 與 `updatedAt`
2. 刪除一律軟刪除（tombstone），否則 iPhone 刪掉的資料合併到 iPad 會復活
3. 庫存由流水帳（`InventoryChange`）推導，不當成可直接改的數字來搬
4. 流水帳（交易、庫存異動、作廢）只新增、不修改、不刪除（目前已是如此）

**欄位保留原則（2026-11-12 修訂）：** 不保留任何雲端預留欄位（`imageURL`、`syncStatus`、帳號欄位等一律刪除；2026-11-06 的「逐一確認後保留」已被推翻，見設計文件 §4、§11）。呼叫 Firebase 的程式碼一律移除。

### Tombstone 會不會讓資料越積越多

不會到需要擔心的程度：

- 軟刪除只是在原本那筆資料加一個 `deletedAt`，**不會多出新資料**；被刪的那筆本來就存在。
- 一筆商品／類別／收款碼的文字資料約幾百 bytes，刪一千筆也才幾百 KB。真正佔空間的是**圖片**，所以軟刪除時圖片檔要**立刻刪掉**，只留文字欄位。
- 已有交易的商品本來就不能刪、只能下架，所以 tombstone 主要出現在「沒賣過就刪掉」的商品、類別、收款碼、場次，數量有限。
- App 裡最大宗的資料是交易與庫存異動（流水帳），它們永遠不刪，跟 tombstone 無關。
- 真的要清，可以定期清掉超過 N 天的 tombstone。代價是：之後匯入比 N 天更舊的備份檔時，那些已刪除的資料可能復活。第一版不需要做。

---

## 2. V1 遺留項目與現況檢查

V1 §11 第 0–7 批全部完成並通過手動測試。以下是沒做、轉進本輪處理的：

| 來源 | 項目 | 本輪處理 |
|------|------|----------|
| V1 Backlog | **交易明細 CSV 重新設計**（每列重複交易欄位、整單折扣是文字不是金額、未用 `CSVExporter.row`、沒有測試、作廢欄位） | 第 3 批 |
| V1 Backlog | 組合／套餐成效報表 | 第 3 批（與查看分析頁一起決定） |
| V1 Backlog | 庫存 +/− 與盤點雙模式（§10） | 未排，留 Backlog |
| V1 Backlog | 類別 icon | 未排，可併入第 6 批 UI |
| V1 Backlog | 商品編輯開放 | 未排，留 Backlog |
| V1 §13 #8 ＋ §1.7 | App 內語言切換去留 | ✅ **決定保留並擴充為三選項**（2026-11-06），見第 6 批 6.1 |
| V1 §13 #2 | 折扣 chip 內建預設值 | 未定，可併入第 6 批 |
| V1 §13 #9 | 場次名稱有交易後要不要鎖 | ✅ **不鎖**（2026-11-06） |
| V1 §14 | 待接同步清單（`SYNC-PENDING` 標記 28 處、登記表第 1–4、8 列） | `SYNC-PENDING` 標記已全部刪除；登記表不再維護。第 2 批（備份）的欄位範圍以 `ARCHITECTURE.md` §4 分類表為準 |

### 2.1 圖片處理現況（2026-11-06 檢查）

`SYNC_ARCHITECTURE_V2.md` §4.3 記的「Product／QRCode／UserProfile 圖片處理完全不一致」**仍然存在**，而且第 5 批的套餐又多了第四種做法：

| 項目 | Product | QRCode | UserProfile | Bundle（套餐） |
|------|---------|--------|-------------|----------------|
| 圖存在哪 | CoreData `imageData: Data?` | CoreData `imageData: Data`（⚠️ 非 optional，沒圖時存空 `Data()`） | CoreData `imageData: Data?` | ⚠️ 檔案 `Application Support/BundleImages/<id>.jpg`（`BundleImageStore`） |
| 顯示元件 | `EntityImageView` | `EntityImageView` | `EntityImageView` | `BundleImageView`（讀檔，沒圖時才轉給 `EntityImageView`） |
| 雲端上傳 | `AuthenticationManager` 內，第 1 批移除 | 同左 | 同左 | 沒有 |

套餐改用檔案，是因為套餐整包存在 `CDEventEntity.bundlesData`（JSON），把圖片塞進去會讓每次讀場次都解一次大 JSON。這個理由成立，但代價就是下面這個 bug。

**🐞 套餐照片換了不會馬上顯示（原因已確認）：**
`BundleImageView` 唯一的輸入是 `bundleId`。換照片時檔案變了，但 `bundleId` 沒變，SwiftUI 判斷這個畫面「輸入沒變」而沿用舊畫面，要等離開再回來才會重新讀檔。一般商品沒問題，是因為圖片放在 `ProductModel.imageData`，換圖後重新載入，輸入跟著變，畫面就會重畫。
（新增套餐通常正常：新 id 是新畫面，而照片在存場次之前就寫好了。）

修法放在第 1 批 1.9。

### 2.2 刪除場次（2026-11-06 檢查；第 1 批 Task 5 已改為軟刪除）

原本刪除場次是**真的刪掉（硬刪除）**，也不檢查有沒有交易。第 1 批 Task 5 起改為**軟刪除**（`EventRepository.deleteEvent` → `SoftDeleteOps.deleteEvent`），有交易的場次仍可刪：

| 資料 | 原本（硬刪除） | 現在（軟刪除） |
|------|----------------|----------------|
| 場次本身 | `context.delete` | 標 `deletedAt`、更新 `updatedAt` |
| 類別、商品 | CoreData Cascade 跟著刪（含圖片） | 未刪除的標 `deletedAt` 與 `deletedWithEvent = true`；商品圖片保留（30 天後由啟動清理） |
| 庫存異動（流水帳） | ⚠️ Cascade 跟著刪，違反「流水帳不刪」 | 不動（關聯規則改 Nullify，永遠不刪） |
| 套餐照片檔 | 存檔成功後刪檔 | 不刪（保留 30 天，由啟動清理處理） |
| 交易 | 保留，但與場次的關聯變成空的（孤兒交易） | 保留，仍掛在場次上；畫面查詢與跨場次報表看不到，復原後回來 |
| 作廢紀錄 | 保留（以 `transactionId` 對應交易） | 保留 |

單獨刪除類別（設定頁移除）：類別與底下未刪除的商品標 `deletedAt`（`deletedWithEvent = false`）；單獨刪除商品：標 `deletedAt` 並清掉圖片。「有交易的商品、類別不能刪」「被套餐引用不能刪」的守衛不變。


---

## 3. 執行順序

> 圖例：`✅` 完成　`⬜` 待做　`🔄` 進行中

| 批次 | 內容 | 依賴 | 分支 | 狀態 |
|------|------|------|------|------|
| 第 1 批 | 移除 Firebase 雲端，保留 Crashlytics＋Analytics；修套餐照片；軟刪除與最近刪除；裝置名稱；庫存由流水帳推導；多收款碼 | — | `feature/RemoveFirebaseSync` | 🟡 程式完成，手動測試 M1–M5 待執行 |
| 第 2 批 | 備份檔匯出／匯入（覆蓋＋合併）、自動備份到 iCloud Drive（2026-11-12 與查看分析交換順序） | 第 1 批 | `feature/LocalBackup`（從 `feature/RemoveFirebaseSync` 開） | ⬜ |
| 第 3 批 | 查看分析與 CSV：確認需要哪些資料、補欄位 | 第 1 批 | 待開 | ⬜ |
| 第 4 批 | 會員收費（StoreKit 2、付費牆、功能權限） | 第 2、3 批 | 待開 | ⬜ |
| 第 5 批 | 沒有會員時看廣告解鎖 | 第 4 批 | 待開 | ⬜ |
| 第 6 批 | UI 優化（含語言、外觀三選項） | 前面各批 | 待開 | ⬜ |
| 第 0 批 | 自動產生的架構圖、循序圖、各頁說明（HTML，第 1 批之前先做） | — | `feature/RemoveFirebaseSync` | ✅ 2026-11-06 |

不受其他批次影響的小 UI 修正可以隨時穿插。

**第 1 批（`feature/RemoveFirebaseSync`）與第 2 批備份（`feature/LocalBackup`，從前者開出）都完成後，才一起併入 `develop`**（2026-11-12 使用者決定，取代 2026-11-06「第 1 批完成就併入」）。develop 目前落後 200 多個 commit，之前的 feature 分支是一條鏈，併入後 develop 就完全跟上。

### 第 1 批 — 移除 Firebase 雲端（分支 `feature/RemoveFirebaseSync`）

| # | 項目 | 狀態 |
|---|------|------|
| 1.1 | **盤點四項保險**（§1）目前的狀態：哪些 entity 缺穩定 id／`updatedAt`、哪些地方是硬刪除、`stock` 是否全由流水帳推導。只盤點，結果寫進本節，修正排進後續 | ✅ 2026-11-06（結果見下方「1.1 盤點結果」） |
| 1.2 | 移除登入：`AuthenticationManager`、登入畫面、Google／Apple 登入、刪除帳號流程；App 開啟直接進主畫面。`UserProfile` 保留（本機個人資料），與帳號綁定的部分改為本機產生的識別 | ✅ 2026-11-12 |
| 1.3 | 移除 Firestore 與 Storage 的**呼叫**：Repository 內的 Firestore 讀寫、各 Model 的 `toFirestoreData`、圖片上傳；`NetworkMonitor` 若只為同步使用則移除 | ✅ 2026-11-12 |
| 1.4 | 同步相關欄位：**逐一列出給使用者確認**保留或刪除（`syncStatus`、`imageURL`、`updatedAt`…）；保留的在宣告處加註解「雲端預留、目前不使用」。`PendingSyncStamp`、`SYNC-PENDING` 標記與 V1 §14 登記表依確認結果處理 | ✅ 2026-11-12 |
| 1.5 | 移除套件：FirebaseAuth、FirebaseFirestore、FirebaseFunctions、FirebaseStorage、GoogleSignIn／GoogleSignInSwift；Alamofire、Kingfisher 若只為雲端圖片使用也一併評估 | ✅ 2026-11-12 |
| 1.6 | 加上 Crashlytics：保留 FirebaseCore、FirebaseAnalytics 與 `GoogleService-Info.plist`，加入 FirebaseCrashlytics 與上傳 dSYM 的建置步驟 | ✅ 2026-11-12 |
| 1.7 | `functions/` 移除（`CLOUD_FUNCTIONS.md` 已於 2026-11-06 移到 `docs/archive/`）；`project.pbxproj` 清掉相關設定 | ✅ 2026-11-12 |
| 1.8 | 文件：`ARCHITECTURE.md` §4 標註「預留（雲端）」欄位並跑 `scripts/check_field_classification.py`；`CONVENTIONS.md` 同步規則改為「暫緩」；`CLAUDE.md` 文件表更新 | ✅ 2026-11-12 |
| 1.9 | **套餐照片換了要馬上顯示**（§2.1）。建議：`BundleModel` 加 `imageUpdatedAt: Date?`（存在 `bundlesData` JSON 內，不用改 CoreData），換照片時更新，並傳進 `BundleImageView` 當輸入；日後雲端也能用它判斷要不要重傳。順便把 `CDQRCodeEntity.imageData` 改成 optional | ✅ 2026-11-12 |
| 1.10 | 欄位清理與 `touch(at:)`：移除同步與帳號欄位，所有寫入點的 `updatedAt` 走 `touch(at:)` | ✅ 2026-11-12 |
| 1.11 | 收銀裝置名稱 `DeviceName`：交易、作廢、庫存異動記下裝置名稱快照 | ✅ 2026-11-12 |
| 1.12 | 庫存推導 `InventoryLedger`／`StockRecalculator`：`stock` = 異動加總，可為負（超賣） | ✅ 2026-11-12 |
| 1.13 | 軟刪除：場次、類別、商品標 `deletedAt`；套餐、折扣（場次 JSON 內）軟刪除 | ✅ 2026-11-12 |
| 1.14 | 最近刪除：列出 30 天內刪除的場次並可復原；超過 30 天啟動時清圖片 | ✅ 2026-11-12 |
| 1.15 | 多收款碼：可新增多個、排序、預設；結帳可切換並記錄於交易（`PaymentQRCodePreference`） | ✅ 2026-11-12 |
| 1.16 | **商品績效顯示目前的名稱**（2026-11-13 追加）：商品、類別改名後，商品績效的排行、類別排行、折扣最多的商品顯示目前名稱；已刪除的才用交易快照名稱。計畫 Task 10 | ✅ |
| 1.17 | **刪除被套餐／組合使用的商品、類別**（2026-11-13 手測後追加，使用者選方案 B）：確認視窗先列出影響；套餐一併刪除、組合拿掉候選（不足 N 件則一併刪除），同一次存檔。順便修「確認後的結果提示被 SwiftUI 吞掉」。規則見套餐設計文件 §4.3（2026-11-13 修訂）；計畫 Task 11 | ✅ |
| 1.18 | **場次頁改用「`onAppear` → ViewModel 讀取 → `@Published`」**（2026-11-16 手測後追加）：場次列表與月曆的場次、交易筆數／金額改由 `EventsViewModel.load()` 一次讀好；修「一打開 App 交易數字是 0」與「刪商品連帶刪的組合，刪類別時仍列在確認視窗」。計畫 Task 12 | ✅ |
| 1.19 | **手測修正**（2026-11-17）：最近刪除復原前先確認、頁面照 DESIGN.md；交易明細資訊區改為交易編號、時間、場次、收銀裝置、付款方式、收款碼，收銀裝置一律顯示；套餐列顯示單價；拿掉「預設收款碼」（電子支付改為場次上次用的 → 排序第一個）。計畫 Task 13 | ✅ |

#### 1.1 盤點結果（2026-11-06）

| 保險 | 現況 | 結論 |
|------|------|------|
| ① 穩定 id＋`updatedAt` | 8 個 entity 都有 UUID `id`（`CDUserProfileEntity` 用字串 `uid`）與 `updatedAt`，寫入點經 `PendingSyncStamp` 設定。**套餐／組合（`BundleModel`）與折扣（`DiscountModel`）存在場次的 JSON 裡，沒有自己的 `updatedAt`**，合併時只能跟著整個場次以新者為準 | ✅ 大致成立；套餐是否要能單獨合併，第 3 批再決定 |
| ② 刪除一律軟刪除 | **全部是硬刪除**，見下表 | ❌ 待改 |
| ③ 庫存由流水帳推導 | `stock` 是存起來的欄位，但所有改庫存的路徑都同時寫入異動（結帳、作廢、新增／編輯商品、複製場次），所以 `stock` 應等於異動加總。兩個例外：結帳／作廢寫入時 `max(…, 0)` 把負數夾成 0（異動照記，會對不上）；編輯商品是寫入絕對值而非差額 | 🟡 成立；第 2 批（備份）合併時一律由異動重算 `stock`，並加一個「stock 是否等於異動加總」的檢查 |
| ④ 流水帳只增不刪 | 交易、作廢紀錄不會被刪；**庫存異動會被刪**：刪商品（明確呼叫 `deleteChanges`）、刪類別與刪場次（CoreData Cascade 連帶刪）。另外登出的 `clearAllLocalData` 會清空全部、登入歸戶的 `updateAllUserIds` 會改寫流水帳的 `userId`（兩者隨 1.2 移除登入一起消失） | ❌ 跟著 ② 一起改 |

硬刪除清單：

| 位置 | 刪什麼 | 前提 | 連帶 |
|------|--------|------|------|
| `EventRepository.deleteEvent` | 場次 | 無（有交易也能刪） | Cascade 刪類別、商品、庫存異動；交易變孤兒；刪套餐照片檔 |
| `EventRepository.updateEvent`（編輯場次移除類別） | 類別 | 沒有交易、商品沒被套餐使用 | Cascade 刪類別下的商品及其庫存異動 |
| `ProductRepository.deleteProduct` | 商品 | 沒有交易、沒被套餐使用 | 明確刪除該商品全部庫存異動 |
| `QRCodeRepository` | 收款碼 | 無 | — |
| `InventoryViewModel`（刪套餐／組合） | 從場次 JSON 移除 | — | 刪套餐照片檔 |
| `LocalDataManager.clearAllLocalData`（登出） | 全部資料 | — | 1.2 移除登入時一併移除 |

**與先前討論的差異：** 原本寫「移除 Firebase 時，會員改用 StoreKit 2」。本批只移除登入，StoreKit 會員判斷放在第 4 批。同步欄位 2026-11-06 改為：逐一給使用者確認後才保留，保留的要在程式碼加註解。

#### 實作與計畫的差異

| 項目 | 原規劃 | 實際 | 原因 |
|------|--------|------|------|
| 清除過期圖片不更新 `updatedAt` | 設計文件 §4：所有修改都要更新 `updatedAt` | `EventRepository.purgeExpiredDeletedImages` 清 `imageData` 時**不** `touch()`（第 2 批合併要沿用這個例外） | 清圖是本機依 `deletedAt` 推導的整理動作；若更新 `updatedAt`，備份合併時，另一台尚未清圖、仍是刪除狀態的副本可能蓋過這台之後的復原 |
| 只改庫存的寫入不更新商品 `updatedAt` | 設計文件 §4：所有修改都要更新 `updatedAt` | `EventRepository.insertLedgerChanges`（結帳、作廢）與 `StockRecalculator.recompute` 改 `stock` 時**不** `touch()`；使用者編輯商品（`updateProduct`、商品編輯連帶庫存調整）與復原救回仍會 `touch()`（第 2 批合併要沿用這個例外） | 庫存由異動推導、合併後會重算；若結帳更新商品 `updatedAt`，另一台帶著舊商品資料的副本在 `updatedAt` 合併時可能蓋掉擁有者改的名稱或價格（controller 裁決 R14） |
| Task 1 改了 `CDUserProfileEntity` 的最終欄位 | 計畫在 Task 2 才改 | 在 Task 1 一併改完 | 移除登入時欄位已無用途，分兩次改只會多一輪 CoreData 變更 |
| Tilli target 設 `ENABLE_USER_SCRIPT_SANDBOXING = NO` | 計畫沒列 | Task 1 設定 | Crashlytics 上傳 dSYM 的建置腳本需要讀寫沙盒外的檔案 |
| 刪除 `firebase.json` 與 `Firebase/` 下的 Firestore／Storage 規則檔 | 計畫沒列 | Task 2 一併刪除 | 沒有 Firestore 與 Storage，規則檔沒有用途 |
| 複製場次時負庫存不帶入 | 計畫沒有說明 | 新場次庫存為 0 | 負庫存是原場次的超賣結果，不該帶進新場次 |
| 「已刪除套餐不擋守衛」的測試 | 計畫放在 Task 5 | 移到 Task 6 | 套餐軟刪除是 Task 6 才實作 |
| 最近刪除列顯示刪除時間 | 計畫漏列（設計文件 §5.3 有） | 列上顯示刪除時間；重複刪除已刪除的場次不重設 `deletedAt` | 與設計文件一致，並避免 30 天倒數被重設 |
| 收款碼編輯頁有自己的 `QRCodeEditViewModel` | 計畫沒列 | Task 8 新增 | 符合 MVVM 規則，編輯頁邏輯不放在 View |
| 商品績效顯示商品與類別目前的名稱（Task 10） | 計畫外追加 | 手動測試後（2026-11-13）追加：`ProductPerformanceViewModel` 的排行、類別排行、折扣最多的商品改用 `dataSource` 裡目前的名稱，已刪除才用交易快照；交易明細與交易紀錄 CSV 維持快照 | 匯出場次後改名，報表顯示最先讀到那筆交易的舊名稱 |
| 刪除被套餐／組合使用的商品、類別（Task 11） | 計畫外追加；brief 列的確認文字三種列共用 | 手動測試後（2026-11-13）追加：`BundleDeletionImpact` 算影響，`SoftDeleteOps.applyBundleImpact` 經 `EventJSONRecords.merged` 寫回，與商品／類別軟刪除同一次存檔、存檔成功後才刪套餐照片；組合修剪列在類別版另用「會移除這個類別的商品」；設定頁同一張表單先後移除多個類別時，後面的確認視窗先扣掉前面已移除的影響；結果提示改為確認視窗關閉後（`InventoryViewModel.alertDidDismiss`）才顯示；移除 `BundleValidator.bundles(referencingAnyOf:)` 與兩個「被套餐使用」拒絕訊息 key | 原本被引用就拒絕，且拒絕訊息在 alert 按鈕動作裡設 `showAlert`，被 SwiftUI 關閉 alert 時蓋掉，看起來「什麼都沒發生」 |
| 場次頁讀取方式統一（Task 12） | 計畫外追加 | 手動測試後（2026-11-16）追加：`EventsViewModel` 持有 `events`、`summaries`，`load()` 在 `onAppear` 與新增／編輯／刪除／複製場次後執行；月曆改讀 `EventsViewModel` 的資料，`EventsCalendarViewModel` 不再持有 Repository；`ProductRepository.fetchBundles(forEventId:)` 改為公開，編輯場次頁刪類別的影響改用它 | 場次頁原本是唯一「畫面直接讀 `EventRepository.events`、在畫面裡現算交易摘要」的頁面：別的 Repository 改場次資料時列表不更新；交易摘要靠登入管理的狀態變動順便重畫，第 1 批移除登入後一打開 App 顯示 0 |
| 拿掉預設收款碼、交易明細一律顯示收銀裝置（Task 13） | 設計文件 §6：預設收款碼是這台的設定，電子支付「上次用的 → 這台預設 → 排序第一個」；§4／§5.5：裝置名稱只在兩台以上時顯示 | 手測後（2026-11-17）使用者決定：沒有預設收款碼，電子支付「場次上次用的 → 排序第一個」；交易明細一律顯示收銀裝置（管理商品的異動紀錄維持兩台以上才顯示） | 場次已記住上次用的收款碼，預設設定和排序重複；交易明細是對帳用，只有一台也要看得到 |

#### 手動測試紀錄

> M1–M5 待使用者執行（腳本見 `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` §12.2）。測試前刪 App 重裝。

| 腳本 | 內容 | 結果 | 日期 | 備註 |
|------|------|------|------|------|
| M1 | 移除登入後的首次啟動 | 待執行 | | |
| M2 | 收銀裝置名稱 | 待執行 | | |
| M3 | 多收款碼 | 待執行 | | |
| M4 | 軟刪除與最近刪除 | 待執行 | | |
| M5 | 30 天圖片清理 | 待執行 | | |

### 第 2 批 — 本機備份與 iCloud 自動備份（2026-11-12 與原第 2 批交換順序）

設計：`docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` §7–§9；實作計畫：`docs/superpowers/plans/2026-11-12-local-backup.md`（分支 `feature/LocalBackup`，從 `feature/RemoveFirebaseSync` 開）。

| # | 項目 | 狀態 |
|---|------|------|
| 2.1 | 備份檔格式 `.tilli`（版本號、圖片、套餐照片）；容忍欄位增減；CoreData 每個欄位都要在備份裡（自動測試檢查） | ⬜ |
| 2.2 | 匯出：整個 App、單一場次（可勾選收款碼） | ⬜ |
| 2.3 | 合併規則（純函式）：流水帳聯集、較新者勝、別台刪除先問、已刪除場次可復原 | ⬜ |
| 2.4 | 匯入寫入：覆蓋、合併（一次存檔，失敗全部撤回）、還原前自動備份 | ⬜ |
| 2.5 | iCloud Drive 自動備份（離開 App、有新資料、間隔 1 小時、保留 7 份）；**需使用者在 Xcode 開 iCloud Documents** | ⬜ |
| 2.6 | 畫面：備份區、匯出場次、匯入流程（刪除確認、復原清單、超賣提示、**價格跟目前不同提示**）、點開 `.tilli` | ⬜ |
| 2.6b | **共用中的場次改價提醒**（2026-11-13 追加，設計文件 §7.4）：匯出或匯入過、且還沒結束的場次，改商品單價、套餐價格、折扣後提醒重新匯出；只提醒不擋 | ⬜ |
| 2.7 | 幫手來回整合測試、手動測試 M6–M16 | ⬜ |

### 第 3 批 — 查看分析與 CSV 需要哪些資料

交易是流水帳快照，**沒記下來的欄位，之後補不回來**（只能從新交易開始有）。App 尚未上架，所以排在備份之後沒有損失（2026-11-12 與備份交換順序）。

**新增任何 CoreData 欄位都要同步加進備份檔**（備份的自動測試會逐一檢查，漏了會失敗）。

| # | 項目 | 狀態 |
|---|------|------|
| 3.1 | 列出查看分析頁（銷售分析、商品績效）要呈現的指標（含套餐／組合成效），逐項確認需要的原始欄位都有記錄 | ⬜ |
| 3.2 | 交易明細 CSV 重新設計（V1 Backlog 列出的四個問題＋套餐／組合欄位＋作廢狀態欄位） | ⬜ |
| 3.3 | 績效頁、銷售分析頁的報表匯出（第 4 批列為會員功能） | ⬜ |
| 3.4 | 補缺的欄位 | ⬜ |

查看分析頁的畫面重新設計（含 `DESIGN.md` 調整）可以在本批做，也可以延到第 6 批；資料面要在本批定案。

### 第 4 批 — 會員收費

**訂閱方案：只有月訂閱，含 7 天免費試用**（2026-11-06 決定；取代 `SYNC_ARCHITECTURE_V2.md` §5 的「年＋月」）。

#### 功能權限（2026-11-06 決定）

| 功能 | 會員 | 非會員 |
|------|------|--------|
| 補記帳 | ✅ 不限 | 看一次廣告 → 可用一次 |
| 作廢交易 | ✅ 不限 | 看一次廣告 → 可用一次 |
| 匯出績效頁、銷售分析頁報表 | ✅ 不限 | 看一次廣告 → 可匯出一次 |
| 商品績效 | ✅ 不限 | 看一次廣告 → 可查看 5 分鐘 |
| 銷售分析 | ✅ 不限 | 看一次廣告 → 可查看 5 分鐘 |
| 最近刪除（查看、復原） | ✅ | 待第 4 批決定（會員功能，見 #10；第 1 批先對所有人開放） |
| 其他（結帳、商品、場次、交易紀錄…） | ✅ | ✅ 免費 |

其他適合放進會員的功能，之後再和使用者討論（候選：多日／永久場次、備份匯出匯入、iCloud 自動備份、組合／套餐成效報表）。

| # | 項目 | 狀態 |
|---|------|------|
| 4.1 | StoreKit 2 月訂閱＋7 天試用、恢復購買 | ⬜ |
| 4.2 | 付費牆畫面 | ⬜ |
| 4.3 | 功能權限檢查（上表）；**結帳流程永遠不能被擋住** | ⬜ |
| 4.4 | ⚠️ **會員變回非會員時，已建立的會員資料怎麼辦**（例如多日／永久場次、會員期間的報表）。**實作前先提出來討論**，原則參考 `SYNC_ARCHITECTURE_V2.md` §5.3：已建立的資料一律可看、可匯出，任何限制都要留一條免費的出路 | ⬜ 待討論 |

### 第 5 批 — 沒有會員時看廣告解鎖

| # | 項目 | 狀態 |
|---|------|------|
| 5.1 | 選廣告 SDK（獎勵型廣告：看完才解鎖）、處理追蹤授權（ATT）與 App 隱私標籤 | ⬜ |
| 5.2 | 解鎖規則：一次性（補記帳、作廢、匯出）與限時 5 分鐘（商品績效、銷售分析）；廣告載入失敗時的處理 | ⬜ |
| 5.3 | 版位：**不可出現在結帳流程**（點餐、付款、付款完成） | ⬜ |
| 5.4 | 會員狀態改變時立即生效 | ⬜ |

### 第 6 批 — UI 優化

| # | 項目 | 狀態 |
|---|------|------|
| 6.1 | **語言三選項**：依系統／中文／英文。目前只有中文、英文兩項，預設寫死 `zh-Hant`，不會跟系統。要一併收斂 V1 §1.7 的本地化三條通道（V1 寫的「保留則須新增 `AppLocale`」路線） | ⬜ |
| 6.2 | **外觀三選項**：依系統／淺色／深色。目前是一個開關（`RootTabView` 的 `darkModeEnabled`），關掉時會強制淺色、不會跟系統 | ⬜ |
| 6.3 | 其他候選：類別 icon、折扣 chip 預設值、查看分析頁畫面（若第 3 批沒做） | ⬜ |

### 第 0 批 — 自動產生的架構圖、循序圖、各頁說明（2026-11-06 決定：第 1 批之前先做）

輸出：專案內 `docs/` 下的本機 HTML，跟程式碼一起進 git，瀏覽器直接開。

| # | 項目 | 狀態 |
|---|------|------|
| 0.1 | 架構圖（分層總覽＋各頁依賴圖）、頁面地圖、資料結構圖：`scripts/build_docs.py` 讀程式碼與 CoreData model **全自動產生** | ✅ |
| 0.2 | 循序圖 6 張（結帳、作廢、新增／編輯商品、進入場次工作區、刪除場次、App 啟動與登入）：`docs/architecture/sequences/*.md` | ✅ |
| 0.3 | 25 個畫面的說明：`docs/architecture/pages.md` | ✅ |
| 0.4 | 自動更新：`.githooks/pre-commit`（重新產生 HTML 並加入 commit，缺說明或循序圖引用不存在的型別時擋下）；`CLAUDE.md` 加維護規則與指令 | ✅ |

#### 實作與計畫的差異

| 項目 | 原規劃 | 實際 | 原因 |
|------|--------|------|------|
| 「畫面」的定義 | — | `View/<頁>/` 底下檔名以 `View` 結尾的檔案（不含 `Components`），共 25 個 | 卡片、區塊等小元件不需要各自的說明 |
| 頁面地圖的連線 | — | 只認畫面本身的型別名（= 檔名） | 同檔案裡宣告的小元件會造成誤連（例：商品表單被誤判會打開場次表單） |
| 架構圖範圍 | — | 只畫 View → ViewModel → Service → Data → 外部套件；Model、Utilities、Extensions、View/Components 不畫 | 每層都會用，畫進去只剩雜訊；因此 Kingfisher（Components）、Alamofire（Utilities）不會出現在圖上 |
| 循序圖檢查 | — | 參與者名稱以 View／ViewModel／Repository／Recorder 等字尾結尾時，必須是程式碼裡存在的型別 | 改名或刪除型別時能抓到過期的圖；流程內容是否正確仍要人工維護 |
| Mermaid | — | 從 CDN 載入（`mermaid@11.4.1`），沒有網路時圖不會顯示 | 不把 3MB 的函式庫放進 repo |
| Hook 啟用 | — | `git config core.hooksPath .githooks`（本機設定，新 clone 要再執行一次，寫在 `CLAUDE.md`） | git 不會自動套用 repo 內的 hook |

先畫現況（含 Firebase）。第 1 批移除後架構圖自動反映；`06-app-launch.md`、`SignInView` 等說明要手動更新。

---

## 4. 待確認事項

| # | 項目 | 狀態 |
|---|------|------|
| 1 | 會員變回非會員時的處理（第 4 批 4.4） | 實作前討論 |
| 2 | ~~iCloud 自動備份的時機與保留份數~~：離開 App 且有新資料、間隔 1 小時、保留 7 份（`docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` §7.1） | ✅ 2026-11-11 |
| 3 | ~~兩台都改過同一個商品~~：以較新者為準，不提示；刪除與復原才詢問（設計文件 §9） | ✅ 2026-11-11 |
| 4 | 廣告 SDK 選擇 | 待定（第 5 批前） |
| — | ~~文件圖表的做法與時程~~ | ✅ 本機 HTML、第 1 批之前先做（2026-11-06） |
| 6 | 其他適合放進會員的功能 | 之後討論 |
| 7 | ~~匯入方式與軟刪除~~：全部軟刪除；還原提供「覆蓋」＋「完整合併」，別台刪除的一律先問；「最近刪除」只復原場次（30 天）；細節見 `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` | ✅ 2026-11-12 |
| 8 | ~~同步欄位去留~~：`syncStatus`、`imageURL`、`photoURL`、帳號欄位全部刪除，**不保留雲端預留欄位**（推翻 §1 欄位保留原則）；`userId` 改為交易類資料的「收銀裝置」；見 `docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md` §4 | ✅ 2026-11-11 |
| 9 | **「我的」頁整頁重新設計**（2026-11-12 記錄）。拿掉登入後：沒有帳號，「個人資料」還要不要；收款碼清單、收銀裝置名稱、最近刪除（會員）、備份區、會員狀態、語言／外觀等設定怎麼分組排序。第 1 批先只拿掉登入相關、新功能用簡單清單放進去 | 之後討論（用畫面討論） |
| 10 | 「最近刪除」是會員功能（2026-11-11）：第 4 批功能權限表要加上，非會員怎麼處理到第 4 批再談 | 第 4 批 |
| — | ~~FirebaseAnalytics 去留~~ | ✅ 留（2026-11-06） |
| — | ~~App 內語言切換去留~~ | ✅ 保留，三選項（2026-11-06） |
| — | ~~是否凍結 CoreData 結構~~ | ✅ 不凍結（2026-11-06） |

---

## 5. 版本記錄

| 日期 | 變更 |
|------|------|
| 2026-11-05 | 初版：決定 V1 只做本機、雲端延後、保留 Crashlytics；整理 V1 遺留項目；排定第 1–6 批 |
| 2026-11-06 | 不凍結 CoreData；保留 Analytics；同步欄位逐一確認後才保留（保留的加註解）；訂閱改為只有月訂閱＋7 天試用；定下會員／非會員（看廣告解鎖）功能表；會員降級處理列為待討論；語言與外觀各三選項；場次名稱不鎖；補 tombstone 說明、圖片處理現況與套餐照片不即時顯示的原因（第 1 批 1.9）；刪除場次現況（§2.2，目前是硬刪除）；新增第 0 批「文件圖表」（本機 HTML、第 1 批之前先做）；各批加分支欄 |
| 2026-11-06 | 第 0 批完成：`scripts/build_docs.py` 產生 `docs/architecture/index.html`（頁面說明、頁面地圖、架構圖、資料結構、循序圖 6 張），pre-commit hook 自動更新與檢查。差異見第 0 批 |
| 2026-11-06 | 文件整理：ARCHITECTURE、CONVENTIONS 移到 `docs/`；FEATURE_PLAN_V1／V2、SYNC_ARCHITECTURE_V2 移到 `docs/plans/`；`_archive/` 改為 `docs/archive/`，並歸檔 RESTRUCTURE_PLAN（實作已與計畫不同）與 CLOUD_FUNCTIONS；DESIGN、PRODUCT 留在根目錄（`.impeccable` 從根目錄讀）；CLAUDE.md 只能在根目錄 |
| 2026-11-12 | 定案本機備份、軟刪除、多收款碼與 Firebase 清理的設計（`docs/superpowers/specs/2026-11-11-local-backup-and-deletion-design.md`）：§4 #7、#8 結案；新增 #9「我的」頁重新設計、#10 最近刪除為會員功能。第 1、3 批項目待寫實作計畫時依設計文件更新 |
