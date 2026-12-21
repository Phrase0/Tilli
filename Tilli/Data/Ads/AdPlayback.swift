//
//  AdPlayback.swift
//  Tilli
//
//  一次廣告播放的結果：等廣告關閉或播不出來，只回報一次。
//  要求播放後 5 秒內廣告沒有出現，就當作播不出來，免得畫面一直等。
//

import Foundation

@MainActor
final class AdPlayback {
    private static let startLimit: Duration = .seconds(5)

    private let sleep: (Duration) async -> Void
    private var hasEarned = false
    private var startTimeout: Task<Void, Never>?
    private var continuation: CheckedContinuation<AdPlayResult, Never>?

    init(sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// 要求播放，等到有結果才回傳
    func run(_ present: () -> Void) async -> AdPlayResult {
        startTimeout = Task { [weak self, sleep] in
            await sleep(Self.startLimit)
            guard !Task.isCancelled else { return }
            self?.failed()
        }
        return await withCheckedContinuation {
            continuation = $0
            present()
        }
    }

    /// 廣告出現在畫面上
    func started() { startTimeout?.cancel() }

    /// 廣告平台保證在關閉之前通知
    func earned() { hasEarned = true }

    func closed() { finish(hasEarned ? .earned : .notFinished) }

    func failed() { finish(.failed) }

    private func finish(_ result: AdPlayResult) {
        startTimeout?.cancel()
        continuation?.resume(returning: result)
        continuation = nil
    }
}
