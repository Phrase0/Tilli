//
//  AdPlaybackTests.swift
//  TilliTests
//
//  一次廣告播放：看完、中途關掉、播不出來；廣告一直沒出現時自己放棄，出現之後不限時間。
//

import XCTest
@testable import Tilli

@MainActor
final class AdPlaybackTests: XCTestCase {

    private var clock: ManualClock!
    private var playback: AdPlayback!
    private var result: AdPlayResult?

    override func setUp() async throws {
        try await super.setUp()
        clock = ManualClock()
        playback = AdPlayback(sleep: { [clock] in await clock!.sleep($0) })
        result = nil
    }

    override func tearDown() async throws {
        playback.failed()
        clock.finish()
        await settle()
        try await super.tearDown()
    }

    private func play() async {
        Task { result = await playback.run {} }
        await settle()
    }

    func testGivesUpWhenTheAdNeverAppears() async {
        await play()
        await clock.advance(seconds: 4)
        XCTAssertNil(result)
        await clock.advance(seconds: 1)
        XCTAssertEqual(result, .failed)
        playback.earned()
        playback.closed()
        await settle()
        XCTAssertEqual(result, .failed, "只回報一次")
    }

    func testNoTimeLimitOnceTheAdIsShowing() async {
        await play()
        playback.started()
        await clock.advance(seconds: 60)
        XCTAssertNil(result)
        playback.earned()
        playback.closed()
        await settle()
        XCTAssertEqual(result, .earned)
    }

    func testClosingEarlyAndFailingToShow() async {
        await play()
        playback.started()
        playback.closed()
        await settle()
        XCTAssertEqual(result, .notFinished)

        result = nil
        playback = AdPlayback(sleep: { [clock] in await clock!.sleep($0) })
        await play()
        playback.failed()
        await settle()
        XCTAssertEqual(result, .failed)
    }
}
