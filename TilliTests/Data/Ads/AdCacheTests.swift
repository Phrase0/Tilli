//
//  AdCacheTests.swift
//  TilliTests
//
//  載好的廣告放一小時就過期；拿出來播之後就沒有了。
//

import XCTest
@testable import Tilli

final class AdCacheTests: XCTestCase {

    private let start = ContinuousClock.now

    func testAdExpiresAfterAnHour() {
        var cache = AdCache<String>()
        XCTAssertFalse(cache.hasFresh(at: start))
        cache.store("廣告", at: start)
        XCTAssertTrue(cache.hasFresh(at: start + .seconds(3599)))
        XCTAssertFalse(cache.hasFresh(at: start + .seconds(3600)))
        XCTAssertNil(cache.take(at: start + .seconds(3600)))
    }

    func testAdCanOnlyBeTakenOnce() {
        var cache = AdCache<String>()
        cache.store("廣告", at: start)
        XCTAssertEqual(cache.take(at: start), "廣告")
        XCTAssertNil(cache.take(at: start))
        XCTAssertFalse(cache.hasFresh(at: start))
    }
}
