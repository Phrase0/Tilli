//
//  MembershipPaywallModifier.swift
//  Tilli
//
//  會員功能被擋住時開付費牆：畫面把被擋的功能放進 `feature`，關閉後自動清空。
//

import SwiftUI

extension View {
    func membershipPaywall(feature: Binding<MembershipFeature?>) -> some View {
        sheet(item: feature) { PaywallView(reason: $0) }
    }
}
