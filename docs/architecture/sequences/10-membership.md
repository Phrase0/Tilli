# 會員狀態與購買

會員狀態只有一個持有者 `MembershipStore`，碰 StoreKit 的只有 `StoreKitSubscriptionSource`。
狀態分兩段讀：先用目前有效的訂閱決定能不能用，續訂細節在背景補，查很慢或查不到都不影響使用。
另外記住「會員有效到哪天、有沒有取消續訂」（UserDefaults）：開 App 時先用它，讀不到訂閱時用到那一天；讀到那一期的退款就立刻停止。已經知道取消續訂的人，同一期內重讀也維持「將結束」，等續訂細節說又開啟了才改回。
重新讀狀態的時機：啟動、回到前景、到期當下、恢復購買、關閉訂閱管理、兌換優惠碼，以及 App 開著時收到的訂閱變動。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant App as TilliApp
    participant PaywallView
    participant MembershipStore
    participant Source as StoreKitSubscriptionSource
    participant MembershipStatus
    participant AS as App Store

    App->>MembershipStore: start()（先用記住的到期日當狀態）
    MembershipStore->>Source: changes()：監聽續訂、退款、別台購買、優惠碼
    MembershipStore->>Source: activeSubscription()
    Source-->>MembershipStore: 目前有效的訂閱（含寬限期、不含退款）
    MembershipStore->>MembershipStatus: derive → 能不能用，記住到期日
    MembershipStore-)Source: renewalDetail()（背景：已取消、寬限期、曾經訂閱）
    MembershipStore->>Source: plans()、isIntroOfferEligible()
    U->>PaywallView: 開始 7 天免費試用／訂閱
    PaywallView->>MembershipStore: purchase(方案)
    MembershipStore->>Source: purchase(planId)
    Source->>AS: Product.purchase
    alt 成功
        Source-->>MembershipStore: success（這筆訂閱的資料）
        MembershipStore->>MembershipStatus: derive → 立刻成為會員
        PaywallView-->>U: 付費牆關閉
    else 等待核准、失敗
        PaywallView-->>U: 提示，留在付費牆（核准後從 changes() 進來）
    else 使用者取消
        PaywallView-->>U: 留在付費牆，不提示
    end
```
