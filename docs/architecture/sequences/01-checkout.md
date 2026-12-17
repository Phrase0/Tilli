# 結帳（現金）

收銀頁從購物車到寫入交易。電子支付的流程相同，只是付款頁換成 `EPaymentView`／`EPaymentViewModel`：進頁面時 `EPaymentViewModel.loadQRCodes` 從 `QRCodeRepository`（`updateDataManagers` 注入）讀收款碼、用 `PaymentQRCodePreference.resolve` 選收款碼（場次上次用的 → 排序第一個，2 個以上可切換），`CheckoutSubmitter` 把選中的收款碼 id 與名稱快照進交易（現金不記），成功後 `PaymentQRCodePreference.setLastUsed` 記下這次用的（只寫 UserDefaults，不碰場次資料）。
兩種付款都經 `CheckoutSubmitter.submit` 送出（寫入邊界）：有補記帳日期才查會員權限（`FeatureAccess`），不能用就拒絕、不會改用現在時間；沒有補記帳的結帳完全不查會員。補記帳按鈕在場次開始日當天起才出現；非會員按了先看廣告（見「看廣告」），看完直接打開。接著用補記帳日期（沒有就用現在）檢查是否在場次期間，不在就拒絕、什麼都不寫；沒有注入寫入點也拒絕。
交易、銷售扣庫存的異動、商品庫存在**同一次存檔**完成，失敗時全部不留。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant POSView
    participant POSViewModel
    participant CheckoutSummaryView
    participant CheckoutSummaryViewModel
    participant CashPaymentView
    participant CashPaymentViewModel
    participant CheckoutSubmitter
    participant CheckoutRecorder
    participant LedgerWriter
    participant DB as CoreData

    U->>POSView: 點商品／套餐加入購物車
    POSView->>POSViewModel: 更新購物車（CartPricing 算價、ComboApplier 套組合）
    U->>POSView: 按「結帳」
    POSView->>CheckoutSummaryView: 打開結帳視窗（CheckoutFlowView）
    U->>CheckoutSummaryView: 確認內容、（可選）改交易日期、選現金
    CheckoutSummaryView->>CheckoutSummaryViewModel: checkout（makePaymentSnapshot 把定價拆成寫入列、帶上補記帳日期；檢查交易日期，通過才導頁）
    CheckoutSummaryView->>CashPaymentView: 帶著定價快照（paymentSnapshot）進付款頁
    CashPaymentView->>CashPaymentViewModel: onAppear：updateDataManagers（LedgerWriter、ProductRepository、會員權限 → 建 CheckoutSubmitter）
    U->>CashPaymentView: 輸入收款金額、按「完成」
    CashPaymentView->>CashPaymentViewModel: performCheckout
    CashPaymentViewModel->>CheckoutSubmitter: submit(快照, 現金, 收款碼 nil, now)
    alt 有補記帳日期、但現在不能用補記帳
        CheckoutSubmitter-->>CashPaymentViewModel: membershipRequired（什麼都不寫）
        CashPaymentViewModel-->>U: 付費牆；關閉後留在付款頁
    else 補記帳日期（沒有就用現在）不在場次期間
        CheckoutSubmitter-->>CashPaymentViewModel: dateRejected（什麼都不寫）
        CashPaymentViewModel-->>U: 「無法新增交易」提示，留在付款頁
    else 沒有注入寫入點（LedgerWriter 或 ProductRepository）
        CheckoutSubmitter-->>CashPaymentViewModel: saveFailed（不呼叫 LedgerWriter，什麼都不寫）
        CashPaymentViewModel-->>U: 「結帳失敗」，留在付款頁
    end
    CheckoutSubmitter->>CheckoutRecorder: stockUpdates（ProductRepository 目前庫存 → 結帳後各商品庫存）
    CheckoutSubmitter->>CheckoutRecorder: makeRecord（RevenueAllocator 攤提折扣）
    CheckoutSubmitter->>LedgerWriter: recordCheckout(交易, 庫存)
    LedgerWriter->>DB: 交易＋銷售異動＋商品庫存，同一次存檔（交易與異動都記下 DeviceName.current()；庫存不夾 0，可為負數）
    alt 存檔失敗
        LedgerWriter-->>CheckoutSubmitter: false
        CheckoutSubmitter-->>CashPaymentViewModel: saveFailed
        CashPaymentViewModel-->>U: 「結帳失敗」，留在付款頁
    else 成功
        LedgerWriter-->>CheckoutSubmitter: true
        Note over CheckoutSubmitter: 有補記帳日期：用掉看廣告得到的那一次（會員沒有作用）
        CheckoutSubmitter-->>CashPaymentViewModel: saved
        CashPaymentView->>POSView: 回報金額並關閉結帳視窗
        POSView->>POSViewModel: loadProducts（EventDataSource.reload）
        POSView-->>U: 視窗關閉後顯示「付款完成」方塊
    end
```
