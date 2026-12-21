# 看廣告

非會員按了會員功能時的流程，提示頁與鎖定頁共用 `AdPromptViewModel`。
作廢、補記帳、匯出：有提示頁，廣告載好後倒數 5 秒自動播，看完得到用一次的通行，寫入或分享成功才用掉。
商品績效、銷售分析：在鎖定頁按「觀看廣告」就播，沒有提示頁，看完可以看 5 分鐘。
通行只在記憶體（`AdPassStore`），關掉 App 就沒了。會員與狀態還沒確認的人完全不碰廣告平台、不問追蹤。
返回、逾時、滑到別的分頁、成為會員、或又按了另一個入口之後，晚到的廣告不播，留給下一次；App 不在前景時不倒數也不播，等載入的 10 秒也暫停。
要求播放後 5 秒廣告沒有出現，當作播不出來（`AdPlayback`）。廣告開始播時提示頁剛好被滑掉：看完照樣接著做原本的動作，播不出來就不再跳付費牆。
進場次工作區時先載好兩種廣告，條件是確定不是會員、而且已經問過追蹤。

```mermaid
sequenceDiagram
    actor U as 攤商
    participant V as 入口畫面
    participant AdPromptViewModel
    participant RewardedAdPlayer
    participant Source as GoogleRewardedAdSource
    participant AdPassStore

    U->>V: 按被擋住的功能
    V->>AdPromptViewModel: start(功能)
    alt 會員狀態還沒確認、沒有東西可匯出
        AdPromptViewModel-->>U: 付費牆（不提廣告）
    end
    AdPromptViewModel->>RewardedAdPlayer: takeOver（別的入口停止等待）
    AdPromptViewModel->>RewardedAdPlayer: prepare()：檢查網路，第一次先問追蹤（選哪個都能看）
    AdPromptViewModel->>RewardedAdPlayer: load（最多等 10 秒）
    RewardedAdPlayer->>Source: load（載好的一小時內重用）
    alt 沒有網路、載不到、超過 10 秒
        AdPromptViewModel-->>U: 付費牆，說明開網路可以看廣告
    end
    opt 用一次的功能
        AdPromptViewModel-->>U: 提示頁倒數 5 秒（可以馬上看、成為會員、返回）
        opt 按「成為會員，跳過廣告」
            AdPromptViewModel-->>U: 付費牆疊在提示頁上，停止倒數
            alt 成為會員
                AdPromptViewModel-->>V: 兩層一起關，接著做原本的動作
            else 關掉付費牆
                AdPromptViewModel-->>U: 回到提示頁，重新 prepare、load、倒數 5 秒
            end
        end
    end
    AdPromptViewModel->>RewardedAdPlayer: play
    RewardedAdPlayer->>Source: play，蓋在最上層
    Source-->>AdPromptViewModel: 看完／沒看完／播不出來
    alt 看完
        AdPromptViewModel->>AdPassStore: grant(功能)
        AdPromptViewModel-->>V: 關閉提示頁，onUnlocked：接著做原本的動作
    else 途中成為會員
        AdPromptViewModel-->>V: 接著做原本的動作，不發通行
    else 沒看完
        AdPromptViewModel-->>V: 回到原本的頁面，什麼都沒得到
    else 播不出來
        AdPromptViewModel-->>U: 付費牆，說明開網路可以看廣告
    end
```
