# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

Tilli 是給台灣市集攤商用的 iOS POS App（SwiftUI + CoreData；Firebase 只留 Crashlytics 與 Analytics，沒有登入與雲端同步）。**尚未上架、沒有真實使用者**：不需資料遷移，CoreData 欄位可直接改，刪 App 重裝即可。

## 文件（先讀相關的，不必全讀）

衝突時依此優先順序：

| 文件 | 用途 |
|------|------|
| `docs/ARCHITECTURE.md` | **資料結構唯一真相來源**。每個 CoreData 欄位都必須在 §4 分類表有一列 |
| `docs/CONVENTIONS.md` | 開發規範：共用計算元件、MVVM、資料同步、測試、多語言、檔案放置 |
| `docs/plans/REFACTOR_PLAN.md` | 重構計畫（七批：CoreData 統一、套餐正式資料表、拆 EventRepository、分層、MVVM、拆大檔、測試與文件）與**執行進度**（§3）、差異表（§4） |
| `docs/plans/FEATURE_PLAN_V2.md` | 本輪功能規劃與**執行進度**（§3 各批次）。每批完成後要更新狀態與「實作與計畫的差異」表 |
| `docs/plans/FEATURE_PLAN_V1.md` | 上一輪（已完成）的規劃、差異表與測試紀錄 |
| `DESIGN.md` / `PRODUCT.md` | UI 設計系統 / 產品定位與使用者情境（留在根目錄：`.impeccable` 設計工具從根目錄讀） |
| `docs/plans/SYNC_ARCHITECTURE_V2.md` | 雲端同步規劃（2026-11-05 決定暫緩，第一版只做本機；合併規則沿用於備份匯入） |
| `docs/architecture/` | 架構地圖（`index.html` 自動產生）：頁面說明 `pages.md`、資料夾說明 `folders.md`、循序圖 `sequences/*.md` 手動維護 |
| `docs/html/features/` | 功能說明頁（手寫 HTML，瀏覽器直接開，含可操作的 demo）：`backup.html` 備份與還原、`oversold-stock.html` 超賣庫存調整。描述**目前規則**，改規則時同一次修改更新 |
| `docs/html/guides/` | 操作步驟頁：`membership-sandbox-testing.html` 訂閱的 Sandbox、法律文件、測試方法；`admob-setup.html` 申請 AdMob 與廣告編號。步驟用 `data-step` 標代號就能打勾，代號不要改（勾選紀錄靠它） |
| `docs/html/mockups/` | 討論當時的畫面草稿，定案後不再更新，現況以程式為準 |

**手寫的 HTML 一律放 `docs/html/`**（`features/`、`guides/`、`mockups/`），不和 `.md` 混放；只有自動產生的架構地圖留在 `docs/architecture/index.html`。`docs/archive/` 是過時文件（含 `functions/` 的說明 `CLOUD_FUNCTIONS.md`，第 1 批移除）。

## 指令

```bash
# 建置
xcodebuild -project Tilli.xcodeproj -scheme Tilli -destination 'generic/platform=iOS Simulator' build

# 全部測試
xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17'

# 單一測試類別 / 方法
xcodebuild test -project Tilli.xcodeproj -scheme Tilli -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:TilliTests/DiscountCalculatorTests
#   -only-testing:TilliTests/DiscountCalculatorTests/testPercentageAppliedBeforeFixedAmount

# 改了 CoreData model 或 ARCHITECTURE.md §4 後必跑
python3 scripts/check_field_classification.py

# 架構地圖：產生 / 檢查（commit 前由 .githooks/pre-commit 自動執行）
python3 scripts/build_docs.py
python3 scripts/build_docs.py --check
# 新 clone 後啟用 hook
git config core.hooksPath .githooks
```

`TilliTests/` 是 file-system-synchronized group，新測試檔放進去即自動納入，不用改 `project.pbxproj`。測試檔照 App 的資料夾放（`Data/…`、`Model/Domain/`、`Service/<領域>/`、`Utilities/…`、`View/<頁>/`、`ViewModel/<頁>/`，放主要被測對象所在的那一層）；`TestHelpers.swift` 等共用工具留在根目錄。

## 架構重點

- 分層：`Data/`（CoreData、Repositories）→ `Model/Domain`（業務模型）→ `Service/<領域>`（無狀態計算）→ `ViewModel/<Page>` ↔ `View/<Page>`（同名資料夾對應）。放置規則見 `CONVENTIONS.md`「檔案組織規範」。
- **交易是流水帳**：`TransactionModel.items` 是 `SummaryItemModel` 的快照（名稱、單價、類別 id 都是交易當下的值，永不回頭更新）；折扣存成 `[AppliedDiscount]`，`amount` 是已 clamp 的快照，不從設定重算。
- **共用計算元件只准一份實作**（`TransactionIndex`、`EventDataSource`、`DiscountCalculator`、`ReportCalculator`、`XLSXWriter`、`ProductAvailability`、`SoftDelete`、`InventoryLedger`、`LedgerWriter`、`CheckoutSubmitter`、`FeatureGate`、`AdPassStore`、`AdPromptViewModel`…），完整清單與「不准再出現」的寫法見 `CONVENTIONS.md`「共用計算元件」。
- 金額一律走 `MoneyHelper`，不用原生 `+ - * /`。
- 保護（如 clamp）放在**寫入邊界**（結帳一律經 `CheckoutSubmitter` 送出），不依賴 View 記得呼叫。守衛只准拒絕，不准靜默改做別的事。
- 場次工作區內的資料一律經 `EventDataSource`，不另外呼叫 Repository。頁面間同步走 `onAppear` + 重新載入。
- 使用者可見文字一律走 `Localizable.xcstrings`（lowerCamelCase key，上方註解中文原文）。

## 架構地圖（docs/architecture/）

- 架構圖、頁面地圖、資料結構圖從程式碼自動產生到 `index.html`，不用手改。
- **新增、刪除、改名畫面**（`View/<頁>/` 底下以 `View` 結尾的檔案）→ 同一次修改更新 `docs/architecture/pages.md`。
- **新增、刪除、改名 `Tilli/` 底下的資料夾** → 同一次修改更新 `docs/architecture/folders.md`。
- **改到循序圖畫的流程**（結帳、作廢、商品存檔、進入工作區、刪除場次、啟動）→ 同一次修改更新 `docs/architecture/sequences/` 對應的檔；新增主要流程就加一張。
- pre-commit hook 會擋下缺說明或循序圖引用不存在型別的 commit，但**流程內容是否正確要靠自己更新**。
- **改到 `docs/html/features/` 有說明頁的功能**（規則、檔案職責、新增／刪除／改名相關檔案、測試數）→ 同一次修改更新該頁內容與「最後更新」。這些頁沒有自動檢查。

## 測試陷阱

- CoreData 測試用 `TestStore.makeInMemoryContainer()`（共用同一份 `NSManagedObjectModel`）。
- `assertionFailure` 在 Debug 測試會 trap：純判斷函式與 assertion 外層拆開，測純函式。
- 測試沒有 `FirebaseApp.configure()`（只有 `TilliApp` 碰 Firebase）：準備資料直接建 `CDxxxEntity`；用 Repository 時一律傳 in-memory container（預設參數是正式資料庫）。
- Mock 放 `TilliTests/TestHelpers.swift`（`static func mock(...)`）；測試名說出預期行為。
