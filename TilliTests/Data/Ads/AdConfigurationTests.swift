//
//  AdConfigurationTests.swift
//  TilliTests
//
//  廣告平台要求的 App 設定：缺 App ID 會在啟動廣告時閃退，缺追蹤說明會在詢問時閃退。
//

import XCTest
@testable import Tilli

final class AdConfigurationTests: XCTestCase {

    private func info(_ key: String) -> Any? { Bundle.main.object(forInfoDictionaryKey: key) }

    func testAppIdIsSet() throws {
        let appId = try XCTUnwrap(info("GADApplicationIdentifier") as? String)
        XCTAssertNotNil(appId.wholeMatch(of: /ca-app-pub-\d{16}~\d{10}/), appId)
    }

    func testAdNetworkIdentifiersAreCompleteAndUnique() throws {
        let items = try XCTUnwrap(info("SKAdNetworkItems") as? [[String: String]])
        let ids = items.compactMap { $0["SKAdNetworkIdentifier"] }
        XCTAssertEqual(ids.count, 50)
        XCTAssertEqual(Set(ids).count, 50)
        XCTAssertTrue(ids.contains("cstr6suwn9.skadnetwork"), "Google 自己的編號")
        XCTAssertTrue(ids.allSatisfy { $0.wholeMatch(of: /[a-z0-9]{10}\.skadnetwork/) != nil })
    }

    func testTrackingDescriptionIsTranslated() throws {
        let expected = [
            "zh-Hant": "用來顯示比較適合你的廣告。不允許也能看廣告。",
            "en": "Used to show ads that suit you better. You can still watch ads if you don't allow this."
        ]
        for (language, text) in expected {
            let path = try XCTUnwrap(Bundle.main.path(forResource: language, ofType: "lproj"))
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(bundle.localizedString(forKey: "NSUserTrackingUsageDescription", value: nil, table: "InfoPlist"), text, language)
        }
    }

    func testEachFormatHasItsOwnAdUnit() {
        let ids = AdFormat.allCases.map(AdUnitID.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertTrue(ids.allSatisfy { $0.wholeMatch(of: /ca-app-pub-\d{16}\/\d{10}/) != nil })
    }
}
