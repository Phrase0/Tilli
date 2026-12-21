//
//  MembershipPaywallModifier.swift
//  Tilli
//
//  會員功能被擋住時開的視窗，兩種：
//  只開付費牆（付款頁、作廢視窗裡的守衛）；先看廣告、看不了才開付費牆（作廢、補記帳、匯出、鎖定頁的入口）。
//

import SwiftUI

extension View {
    /// 只開付費牆：畫面把被擋的功能放進 `feature`，關閉後自動清空
    func membershipPaywall(feature: Binding<MembershipFeature?>) -> some View {
        sheet(item: feature) { PaywallView(reason: $0) }
    }

    /// 可以看廣告的入口：畫面呼叫 `prompt.start`，看完廣告或成為會員、視窗關閉後呼叫 `onUnlocked`，由畫面接著做原本的動作
    func membershipPaywall(_ prompt: AdPromptViewModel, onUnlocked: @escaping (MembershipFeature) -> Void = { _ in }) -> some View {
        modifier(AdPromptModifier(viewModel: prompt, onUnlocked: onUnlocked))
    }
}

private struct AdPromptModifier: ViewModifier {
    @ObservedObject var viewModel: AdPromptViewModel
    let onUnlocked: (MembershipFeature) -> Void

    @EnvironmentObject private var membershipStore: MembershipStore
    @EnvironmentObject private var adPasses: AdPassStore
    @EnvironmentObject private var adPlayer: RewardedAdPlayer
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { viewModel.isPresented }, set: { if !$0 { viewModel.windowDismissed() } }),
                   onDismiss: continueIfUnlocked) {
                AdPromptView(viewModel: viewModel)
            }
            .onAppear {
                viewModel.updateDataManagers(player: adPlayer, passes: adPasses,
                                             status: { [weak membershipStore] in membershipStore?.status ?? .unknown })
            }
            .onChange(of: viewModel.continuesWithoutWindow) { _, isReady in if isReady { continueIfUnlocked() } }
            .onDisappear { viewModel.cancelWaiting() }
            .onChange(of: scenePhase, initial: true) { _, phase in viewModel.setActive(phase == .active) }
            .onChange(of: membershipStore.status.isEntitled) { viewModel.membershipChanged() }
    }

    private func continueIfUnlocked() {
        if let feature = viewModel.takeUnlocked() { onUnlocked(feature) }
    }
}
