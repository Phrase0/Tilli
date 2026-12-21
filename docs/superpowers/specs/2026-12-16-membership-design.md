# 會員收費：StoreKit 2 訂閱、功能權限、「設定」頁改版

> 建立日期：2026-12-16　最後更新：2026-12-21　狀態：**完成，手動測試 M29–M55 全部通過（2026-12-21）**；內容是目前的做法，§9 列出上架前要準備的事
> 「設定」頁原本叫「我的」頁（`MyPage`／`MyView`），2026-12-16 使用者決定改名
> 分支：`feature/Membership`（從 `develop` 開）　對應計畫：`FEATURE_PLAN_V2.md` 第 4 批（4.1～4.10）
> 畫面草稿：`docs/html/mockups/membership-my-page-mockups.html`（討論時的草稿：當時叫「我的」頁、六種狀態，沒有「確認續訂中」；目前文案以程式為準）
> 實作計畫：`docs/superpowers/plans/2026-12-16-membership.md`

---

## 1. 為什麼做

Tilli 的核心（結帳、商品、庫存、場次、備份）要永遠免費——這是產品定位（`PRODUCT.md`：不綁硬體、不抽成、核心功能免費）。要有收入，只能賣「事後回頭看、事後更正」的功能：看商品績效與銷售分析、匯出 Excel 報表、作廢交易、補記帳。

使用者是個人攤商，收入有季節性、沒有固定店面，也不是每個月都在營業。所以價格要便宜到不用想（月 NT$ 90、年 NT$ 790，暫定），而且**任何時候都不能影響收銀**。

這一批只做「會員」本身：誰是會員、哪些功能要會員、付費牆、「設定」頁怎麼放。**非會員看廣告暫時使用是第 5 批**，本批完成時非會員碰到會員功能就是直接被擋。

## 2. 目標、非目標、反目標

**目標**
1. 用 StoreKit 2 判斷會員：月訂閱＋年訂閱（同一群組）、7 天試用只給一次、恢復購買、管理訂閱。
2. 5 項會員功能（補記帳、作廢、報表匯出、商品績效、銷售分析）有統一的權限判斷，非會員被導向付費牆。
3. 「設定」頁改版（頂部會員卡，其餘分組）。
4. 拿掉沒有用的個人資料（連資料層）。
5. 拿掉舊的假會員開關，留下 Debug 版可切換會員狀態的測試開關，與可測購買流程的 StoreKit 設定檔。
6. 優惠碼兌換入口（Apple 訂閱優惠碼，付費牆與會員管理頁各一個）。
7. 兩個 Analytics 事件，知道是哪個功能把人帶到付費牆（§6.10）。

**非目標（本批不做）**
- 看廣告暫時使用（第 5 批）。權限判斷要設計成第 5 批能直接加「暫時放行」，但本批不做。
- 自己的伺服器、收據驗證、帳號系統。
- 家人共享、促銷價、雙邊獎勵的推薦碼（需要伺服器與帳號，與「本機、無帳號」衝突）。
- 限制場次類型（多日、永久）、限制備份、限制最近刪除。
- 付費牆以外的 Analytics 事件、訂閱營收分析（App Store Connect 本身就有轉換、續訂、取消與營收統計）。

**反目標（就算技術上可行也算失敗）**
- 任何會員判斷擋到結帳流程（點餐、付款、付款完成）。
- 會員降級後，任何已建立的資料被鎖、被隱藏、或無法匯出。
- 守衛靜默改做別的事（例如沒有補記帳權限就偷偷改成用現在時間結帳）。守衛只准拒絕。
- 離線時會員被當成非會員（市集常沒有網路）。

## 3. 使用者已決定的事

| # | 決定 |
|---|------|
| 1 | 訂閱方案：月＋年，同一個訂閱群組，7 天免費試用只給一次。暫定月 NT$ 90、年 NT$ 790（約省 27%），以 App Store Connect 可選級距為準 |
| 2 | 會員功能 5 項：補記帳、作廢交易、**報表匯出（所有 Excel：交易明細、商品績效、銷售分析、庫存）**、商品績效、銷售分析。非會員只能在 App 內看交易明細與庫存。備份檔與場次檔（`.tilli`）匯出維持免費 |
| 3 | 永遠免費：結帳、商品與庫存、場次（單日／多日／永久）、備份與還原、iCloud 自動備份、場次檔匯出匯入、最近刪除 |
| 4 | 不限制場次類型；降級後沒有任何資料被鎖 |
| 5 | 非會員：本批直接被擋（導向付費牆），第 5 批才加看廣告 |
| 6 | 「設定」頁用方案 B：頂部會員卡，其餘分「店家／資料／偏好／關於」；拿掉個人資料與店家資料 |
| 7 | 付費牆不放「永遠免費」那段說明 |
| 8 | 舊假會員（`debugIsPro`、`TilliProSheetView`）拿掉；最後要留一個可以手動測試會員狀態的版本 |
| 9 | 畫面配色、字級、圓角一律照 `DESIGN.md`：沒有綠、橘、藍、漸層；「會員中」用墨黑膠囊；用字不用「解鎖」這類行銷詞 |
| 10 | 優惠碼：用 Apple 訂閱優惠碼，本批做兌換入口；不做雙邊獎勵的推薦碼 |
| 11 | TestFlight 與 App Store 版**都沒有**測試用會員開關（兩者都是 Release 設定，不加執行時判斷）；TestFlight 直接按訂閱測試（不會扣款），優惠碼用沙箱優惠碼測（§6.9） |
| 12 | 加兩個 Analytics 事件：`paywall_shown`、`purchase_success` |
| 13 | 隱私權政策網址、使用條款屬「上架前準備」，不卡開發 |

## 4. 約束

- 最低 iOS 17.6：可用 StoreKit 2（`Product`、`Transaction.currentEntitlements`、`AppStore.sync()`）。
- 離線可用：StoreKit 2 的 `currentEntitlements` 靠裝置上已驗證的簽章交易，不需要網路。實作後必須用飛航模式實測（§8 手動測試）。
- 本機優先、無伺服器、無帳號：會員綁 Apple ID，換機用「恢復購買」。
- 金額一律走 `MoneyHelper`；訂閱價格直接用 `Product.displayPrice`（含當地幣別與稅），不自己格式化。
- 使用者可見文字走 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文）。
- 新功能按 `CONVENTIONS.md`：純計算放 `Service/<領域>/`、持有 StoreKit 的物件放 `Data/`、畫面對應 `View/<頁>/` 與 `ViewModel/<頁>/`；新資料夾要更新 `docs/architecture/folders.md`，新畫面要更新 `pages.md`。
- 測試沒有 `FirebaseApp.configure()`；StoreKit 相關程式必須能用假資料測（純函式＋可替換的來源）。

## 5. 做法的選項

### 5.1 怎麼接 StoreKit

| 方案 | 說明 | 取捨 |
|------|------|------|
| A. 原生 StoreKit 2（建議） | 自己寫一個薄薄的 `MembershipStore`（讀商品、買、恢復、監聽交易更新），其餘判斷是純函式 | 沒有第三方依賴、沒有伺服器，符合「Firebase 只留 Crashlytics 與 Analytics」；要自己處理狀態與測試 |
| B. RevenueCat 等第三方 SDK | 由 SDK 管收據、狀態、後台報表 | 方便，但多一個依賴與後台、使用者資料經過第三方，與「本機、無帳號」方向不合；目前只有一個方案群組，不需要 |

**選 A。**

### 5.2 付費牆畫面

| 方案 | 說明 | 取捨 |
|------|------|------|
| A. 自己畫（建議） | 用 `Product` 資料自己排版（草稿那版） | 完全符合 `DESIGN.md`（墨黑按鈕、膠囊切換）；審核必備的文字要自己放齊 |
| B. 系統的 `SubscriptionStoreView` | iOS 17 內建，自動帶齊審核文字 | 按鈕樣式與配色受系統限制，無法符合 `DESIGN.md` 的黑色主按鈕 |

**選 A**，並把審核必備的文字列成檢查項（§6.5）。

### 5.3 權限判斷放哪裡

| 方案 | 說明 | 取捨 |
|------|------|------|
| A. 各畫面自己判斷是不是會員 | 簡單 | 每個入口各寫一份；第 5 批加廣告時要全部改；寫入邊界漏掉就繞過 |
| B. 一份純函式判斷＋寫入邊界守衛＋畫面提示（建議） | `FeatureGate` 是唯一判斷；UI 在入口顯示付費牆；真正的寫入／匯出路徑再守一次 | 符合 `CLAUDE.md`「保護放在寫入邊界」；第 5 批只要擴充 `FeatureGate` 的輸入 |

**選 B。**

## 6. 設計

### 6.1 會員狀態與權限判斷（純計算，`Service/Membership/`）

- `MembershipStatus`：`unknown`（還沒讀到）、`none`（從沒訂閱）、`trial(until)`、`member(renewsAt)`、`confirmingRenewal(until)`（到期日已過、還讀不到續訂，緩衝一天）、`cancelledActive(until)`（已取消、還沒到期）、`gracePeriod(until)`（扣款失敗、寬限期內）、`expired`。
  `isEntitled`：`trial`、`member`、`confirmingRenewal`、`cancelledActive`、`gracePeriod` 為 true；`unknown`、`none`、`expired` 為 false。
- `MembershipStatus.derive(from:)`：輸入是一個單純的值（目前有效交易的產品、是否試用期、到期日、是否取消續訂、是否扣款重試中、現在時間），輸出狀態。**不碰 StoreKit**，所以可以用假資料測每種狀態與邊界（剛好到期、差 1 秒）。`confirmingRenewal` 不從這裡來，由 `MembershipStore` 依記住的日期決定。
- `MembershipFeature`：`backfill`、`voidTransaction`、`exportReport`、`productPerformance`、`salesAnalytics`。
- `FeatureGate.isAllowed(_ feature:, status:) -> Bool`：本批只看 `status.isEntitled`。**第 5 批在這裡加「廣告暫時放行」的輸入**，不要在別處另外判斷。
- 不在這份判斷裡的功能（結帳、商品、場次、備份…）**根本沒有列舉**，所以不可能被誤擋。新增 `MembershipFeature` 要在 `docs` 與測試同步。

### 6.2 StoreKit 持有者（`Data/Membership/MembershipStore.swift`）

- `@MainActor final class MembershipStore: ObservableObject`，由 `TilliApp` 持有並以 `environmentObject` 注入，和其他 Repository 同一種方式。
- `@Published private(set) var status: MembershipStatus`（啟動時是 `unknown`）。
- StoreKit 呼叫全部在 `StoreKitSubscriptionSource`（實作 `SubscriptionSource`），`MembershipStore` 只有判斷，自動測試換成假來源。
- 狀態分兩段讀：
  1. `Transaction.currentEntitlements` 決定放不放行（Apple 文件：包含寬限期、排除退款）。
  2. 續訂細節（已取消、寬限期結束日、曾經訂閱）用 `Product.SubscriptionInfo.status(for:)` 在背景補，查很慢或查不到都不影響放行。
- **記住會員有效到哪天、是哪一種狀態**（UserDefaults `membershipValidUntil`、`membershipRememberedKind`）：啟動時先用它，系統讀不到訂閱時，到期前仍放行。原因：iOS 26.5 的版本說明寫到，手機用非西曆（例如民國曆）時 `currentEntitlements` 可能是空的。讀到明確的退款紀錄、或目前的 Apple ID 沒有訂閱紀錄（換帳號）會立刻停止；其他讀不到的情況用到當期結束。
- **續訂日緩衝一天**（使用者決定，2026-12-17）：到期後讀不到續訂，多放行一天；已知取消、扣款失敗的寬限期結束、退款沒有緩衝。離線時分不出沒網路和扣款失敗，沒續訂成功的人最多多用一天。
- 長駐監聽 `Transaction.updates`（續訂、退款、別台購買、優惠碼）。取消續訂與到期不一定有通知，所以回到前景、關閉訂閱管理、到期當下各重算一次。
- 動作：`purchase(_ plan)`（`.success` 驗證通過後 `finish()` 並更新狀態；`.userCancelled`、`.pending` 不當錯誤）、`restore()`（`AppStore.sync()` 後重算，沒有馬上讀到訂閱時最多等續訂細節 5 秒）、`openManageSubscriptions()`（`AppStore.showManageSubscriptions`）。
- `isEligibleForIntroOffer`：讀訂閱群組的試用資格，決定付費牆要不要顯示「免費試用 7 天」。
- 讀不到商品（沒網路、商品還沒在 App Store Connect 建好）：付費牆顯示「暫時無法取得價格，請稍後再試」與重試（讀取中是轉圈，不是錯誤文字），**不影響已是會員者**（會員狀態不依賴商品列表）。
- **產品識別碼與群組**：月、年各一個，放同一個訂閱群組，名稱用常數集中一處（暫定 `tilli.membership.monthly`、`tilli.membership.yearly`，需與 App Store Connect 一致，§9）。
- **Debug 覆蓋**：`#if DEBUG` 提供 `debugOverride: DebugMembershipStatus?`（存 UserDefaults，只有 Debug 建置才編譯）。有值時 `status` 直接用它，用於「設定」頁的 Debug 區（§6.6）。Release 建置沒有這段程式。

### 6.3 權限入口與寫入邊界

每一項都是「畫面入口提示」＋「寫入／匯出路徑上的守衛」兩層。守衛只回傳拒絕，畫面收到拒絕就開付費牆。

| 功能 | 畫面入口（非會員） | 寫入邊界守衛 |
|------|------------------|-------------|
| 補記帳 | 訂單摘要頁的「補記帳」按鈕（場次開始日當天起才顯示）：點下去開付費牆，不切換補記帳模式 | `CheckoutSubmitter`：`snapshot.occurredAt != nil` 且 `FeatureGate` 不放行 → 回傳新的 `CheckoutOutcome`（會員功能被擋），什麼都不寫。**沒有補記帳的結帳完全不經過這個判斷** |
| 作廢交易 | 交易明細頁的「作廢交易」按鈕：點下去開付費牆，不開作廢視窗 | `VoidTransactionViewModel` 送出前檢查，不放行就拒絕、不寫 |
| 報表匯出（Excel） | 報表頁三個分頁的匯出按鈕、管理商品頁（庫存）的匯出按鈕：點下去開付費牆。**備份檔與場次檔（`.tilli`）匯出維持免費** | `ReportsViewModel.prepareExport()`（任何分頁）與 `InventoryViewModel.prepareExport()`：不放行 → 拒絕、不產生檔案 |
| 商品績效、銷售分析 | 這兩個分頁整頁顯示「<功能名>是會員功能」與開付費牆的按鈕，不顯示內容，也不做報表計算 | 不需要（只讀、不寫入） |

- **結帳流程永遠不經過任何會員判斷**，除了上面「補記帳」那一條（它是結帳的附加選項，不是結帳本身）。
- 守衛的判斷抽成純函式再被包起來，**不要把判斷寫在 `assertionFailure` 裡**（`CLAUDE.md` 測試陷阱）。
- 狀態還是 `unknown`（啟動後極短時間）時視為未放行，付費牆顯示「確認中」；一旦狀態變成已是會員，付費牆自己關閉，使用者再點一次即可。

### 6.4 「設定」頁（`View/SettingPage/SettingView.swift`）

場次頁右上角的齒輪圖示進入。照草稿方案 B：
- 頂部會員卡（依會員狀態切換說明、膠囊、按鈕，內容在 `MembershipCardContent`）；點擊：非會員與已結束進付費牆，其餘進會員管理頁。
- 下面分四組：店家（收銀裝置名稱、我的收款碼）、資料（備份與還原、最近刪除）、偏好（語言、計算機、深色模式）、關於（App 版本、隱私權政策、使用條款）。會員打不開付費牆，所以兩個連結在這裡也要有。
- 拿掉：個人資料卡與編輯頁。

### 6.5 付費牆與會員管理頁

付費牆（`View/SettingPage/PaywallView.swift`）：
- 兩個進入點：從「設定」頁、被功能擋住（上方一張卡說「<功能名>是會員功能」）。導覽列標題都是「Tilli 會員」，右上角 ✕ 關閉。
- 內容：5 項會員功能列表、月／年膠囊切換（預設年，顯示省多少 %，由兩個 `Product.price` 算，用 `MoneyHelper`；年方案另外寫「約每月多少」）、價格與試用說明、「開始 7 天免費試用」黑色主按鈕（沒有試用資格時改「訂閱」）、「恢復購買」次要按鈕。
- **App Store 審核必備**（缺一個就可能被退）：價格與計費週期、試用天數與結束後的收費、自動續訂與取消方式（iOS 設定 › Apple ID › 訂閱項目）、恢復購買按鈕、使用條款與隱私權政策連結（可用 Apple 標準 EULA；隱私權政策網址要自己準備，§9）。
- 第 5 批會在被功能擋住那一版加「看廣告」按鈕；本批沒有。

會員管理頁：狀態、下次扣款或結束日（確認續訂中不顯示日期）、管理訂閱、恢復購買、兌換優惠碼。取消不在 App 內做。

購買視窗與「管理訂閱」打開的畫面都是 Apple 的：文字、語言、關閉按鈕不能改。用 Xcode 測試時是測試版，部分文字固定是英文。

### 6.6 舊假會員與 Debug 測試

- 已刪除 `TilliProSheetView.swift`、`@AppStorage("debugIsPro")` 與相關字串。
- 「設定」頁最下方（只在 Debug 建置）加「測試用」區：選擇會員狀態（真實狀態、七種狀態）。選了就套用 `MembershipStore.debugOverride`，用於手動測試每種狀態的畫面與功能放行／拒絕。
- 加一份 StoreKit 設定檔（`.storekit`，放專案裡，供模擬器與實機用 Xcode 跑時測購買、取消、試用到期、扣款失敗、退款）。
- 「最後要留可以測試的版本」：第 4 批結束時，Debug 建置有上述測試區與 StoreKit 設定檔。**TestFlight 與 App Store 版都沒有測試區**：兩者都用 Release 設定打包，`#if DEBUG` 本來就不存在，刻意不加「執行時判斷是不是 TestFlight」（正式版會帶著隱藏功能）。TestFlight 的購買都在沙箱環境，不會扣款，測試者直接按訂閱就能用會員功能（一天續訂一次，最多 6 次）。一次性優惠碼要等 App 上架才能兌換，上架前不能拿來發給測試者。

### 6.7 拿掉個人資料

`CDUserProfileEntity` 只有名稱與照片，只在「我的」頁（現在的「設定」頁）顯示，匯出檔、報表、收據都沒讀它，且與「收銀裝置名稱」重疊（裝置名稱才會寫進交易、作廢與場次擁有者）。未來要把店名放進報表抬頭，再加欄位就好；上架後才刪欄位要處理備份相容，所以現在一併刪。

範圍：
- 刪：`ProfileEditView`、`ProfileEditViewModel`、`UserRepository`、`CDUserProfileEntity`（含 `+Mapping`、`+CoreDataClass`、`+CoreDataProperties` 與 CoreData 模型的 entity）。
- 改：`TilliApp`（移除 `UserRepository` 與 `environmentObject`）、`BackupExporter`／`BackupImporter`／`BackupSnapshot`（移除 `profile`）、`SampleDataSeeder`（如有）、字串（`profileEdit*`、`myNoName`、`myEditProfile`）。
- 舊備份檔若帶 `profile` 欄位：不認得的欄位直接忽略（現有備份規範已要求新欄位用 `decodeIfPresent`；移除欄位時確認解碼不報錯）。
- 文件：`ARCHITECTURE.md` §4 分類表刪掉 `CDUserProfileEntity` 各列，改完跑 `python3 scripts/check_field_classification.py`；`docs/architecture/pages.md`、`folders.md`、`docs/html/features/backup.html` 若提到個人資料一併更新。
- 測試：`ReportsAndSettingPageViewLogicTests`、`TilliSmokeTests`、`BackupImporterTests`、`BackupExporterTests`、`EntityMappingRoundTripTests` 裡與 profile 有關的部分刪掉或改寫。

### 6.8 文件與規範同步

- `CONVENTIONS.md`「共用計算元件」表新增 `MembershipStatus`／`FeatureGate`（會員判斷唯一來源；不准各畫面自己判斷是不是會員）與 `MembershipStore`；MVVM 注入清單補上 `MembershipStore`。
- `docs/architecture/`：`folders.md`（新資料夾 `Service/Membership/`、`Data/Membership/`）、`pages.md`（付費牆、會員管理頁新增；個人資料編輯頁刪除）、循序圖：結帳（補記帳守衛）、作廢（守衛）各補一段；新增一張「訂閱與會員狀態」循序圖。
- `FEATURE_PLAN_V2.md` 第 4 批各項狀態與差異表，完成時更新。
- `docs/html/features/backup.html`：移除個人資料相關說明（若有）。

### 6.9 優惠碼兌換

- Apple 的訂閱優惠碼在 App Store Connect 建立（一次性碼或自訂碼，內容如免費 1 個月、3 個月），使用者可在 App Store 兌換，或在 App 內輸入。
- 本批在付費牆與會員管理頁各加一個「兌換優惠碼」，呼叫 `AppStore.presentOfferCodeRedeemSheet(in:)`（`MembershipStore.presentOfferCodeRedeemSheet()`）。兌換後的訂閱經 `Transaction.updates` 進來，會員狀態自動更新，不另外處理。
- **一次性碼與自訂碼要等 App 上架（「銷售準備就緒」）才能兌換**，一次性碼一次最少 500 組。上架前測試兌換用**沙箱優惠碼**（App Store Connect 的優惠頁建立，一次最少 10 組）或 StoreKit 設定檔裡的 `FREE1MONTH`。
- 上架後建議的碼（由使用者在 App Store Connect 建立）：早期使用者與朋友用一次性碼、免費 1 個月；市集主辦方或攤商社群合作用自訂碼、免費 3 個月、限新訂閱者。數量與資格上限以 App Store Connect 當時規則為準。
- 不做兩邊都有獎勵的推薦碼：要記錄誰推薦誰，需要伺服器與帳號。

### 6.10 Analytics 事件

專案目前沒有任何 `logEvent`。App Store Connect 已提供訂閱轉換、續訂、取消與營收統計，Firebase 只補一件它沒有的事：是哪個功能把人帶到付費牆。

- `paywall_shown`，參數 `source`：`backfill`、`void`、`export_report`、`product_performance`、`sales_analytics`、`settings`（從「設定」頁打開）。
- `purchase_success`，參數 `plan`：`monthly` 或 `yearly`。
- 不帶價格、不帶任何識別資料。事件名稱與參數用純函式組（`MembershipAnalyticsEvent`），再由 `MembershipAnalytics.log` 呼叫 Firebase；這樣可以單元測試而不碰 Firebase。
- App Privacy 標籤：Analytics 本來就在 App 裡，標籤上已要宣告；本批沒有新增收集的資料類型。

## 7. 資料與相容

- 新增：沒有 CoreData 欄位。會員狀態不存本機資料庫（由 StoreKit 決定）；UserDefaults 只有「會員有效到哪天」、「是哪一種狀態」與 Debug 覆蓋。
- 刪除：`CDUserProfileEntity`。尚未上架，不需要資料遷移，刪 App 重裝即可（`CLAUDE.md`）。
- 備份格式：`BackupSnapshot` 拿掉 `profile`；匯入時忽略舊檔裡的 `profile`。

## 8. 測試

自動測試（純函式與假來源）：
- `MembershipStatus.derive`：每種狀態、試用到期當天、到期前後一秒、取消續訂但未到期、扣款重試中。
- `FeatureGate`：每個 `MembershipFeature` × 每個狀態的放行／拒絕；未列舉的功能不存在。
- `CheckoutSubmitter`：非會員＋補記帳 → 拒絕且不寫入（交易數、庫存異動不變）；非會員＋一般結帳 → 照常成功；會員＋補記帳 → 成功；沒有任何路徑在拒絕時改用現在時間。
- `VoidTransactionViewModel`、`ReportsViewModel.prepareExport`：非會員拒絕、會員通過；報表頁每個分頁與庫存兩個匯出入口都被擋，備份與場次檔匯出不受影響。
- 備份：匯出不含 `profile`；匯入含 `profile` 的舊檔不報錯。
- `MembershipStore`：用假的 `SubscriptionSource` 測狀態判斷、記住的到期日、退款、細節查詢沒有回應、購買結果。
- 真正的購買、取消、到期、退款用 StoreKit 設定檔在 Xcode 手動測。`SKTestSession` 在 Xcode 26.3 的 iOS 26.3 模擬器不能用（`SKInternalErrorDomain 3`；Apple 在 26.5、26.6 的版本說明列為已修正），升級 Xcode 後可再評估。

手動測試 M29–M55 在 `FEATURE_PLAN_V2.md` 第 4 批（只維護那一份），涵蓋：每種會員狀態的「設定」頁與付費牆、購買（月／年）、試用、取消、到期、扣款失敗、恢復購買（換裝置或重裝）、飛航模式、深色模式、英文介面、被擋時的畫面、結帳全程不被擋、降級後資料完整。

## 9. 待確認與我的判斷

**需要使用者準備（上架前，不卡開發）**
1. 隱私權政策網址與使用條款網址。內部測試不需要；TestFlight 對外測試與正式送審要有。政策要寫到 Crashlytics 與 Analytics 收集什麼。使用條款可用 Apple 標準 EULA。程式先用一個佔位網址常數，網址確定後改一處。
2. App Store Connect：訂閱群組、月／年兩個產品、價格級距（NT$ 90 與 790 是否有對應級距）、各語言的顯示名稱與說明、審核用截圖；優惠碼（§6.9）。
3. Apple 開發者帳號的付費 App 合約、銀行與稅務資料、小型企業計畫（15% 抽成）申請——沒完成時 TestFlight 與正式的購買都測不了。

**我替使用者做的判斷（請檢查）**
- （已由使用者決定，2026-12-16）所有 Excel 匯出都是會員功能，包含交易明細與庫存；非會員的資料只能在 App 內看。副作用：要把資料給會計師就得訂閱。備份檔與場次檔不是報表，維持免費。
- （已由使用者決定，2026-12-16）讀不到訂閱時，用記住的到期日放行到當期結束；代價是完全讀不到紀錄時，退款的人可能用到當期結束（§6.2）。
- （使用者決定，2026-12-17）續訂日緩衝一天；還沒開始的場次不顯示補記帳；付費牆的年方案加上約每月多少錢；付費牆用右上角 ✕ 關閉。
- 付費牆預設選年訂閱。
- 狀態 `unknown` 視為未放行，付費牆顯示「確認中」，變成會員後自動關閉。
- 產品識別碼先用 `tilli.membership.monthly`／`tilli.membership.yearly`。
- 第 4 批完成、第 5 批未做時，非會員會被直接擋，這段不會上架。

**留給實作者決定**
- 檔案細部命名與資料夾（依 `CONVENTIONS.md`）。
- 付費牆內部元件拆法；膠囊切換用現有元件還是新做。
- `MembershipStore` 與 View 的注入細節（`environmentObject` vs 傳 closure），只要守衛判斷能用假資料測。
