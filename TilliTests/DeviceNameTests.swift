//
//  DeviceNameTests.swift
//  TilliTests
//
//  收銀裝置名稱：預設用裝置型號、改名後空白就回到預設、同場次有兩個以上不同名稱才顯示。
//

import XCTest
@testable import Tilli

final class DeviceNameTests: XCTestCase {

    private func freshDefaults(_ name: String) -> UserDefaults {
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    func testDefaultsToDeviceModel() {
        let d = freshDefaults(#function)
        XCTAssertEqual(DeviceName.current(defaults: d, model: "iPhone"), "iPhone")
        XCTAssertFalse(DeviceName.isCustomized(defaults: d))
    }

    func testCustomNameIsUsedAndTrimmed() {
        let d = freshDefaults(#function)
        DeviceName.set("  小美的 iPhone ", defaults: d)
        XCTAssertEqual(DeviceName.current(defaults: d, model: "iPad"), "小美的 iPhone")
        XCTAssertTrue(DeviceName.isCustomized(defaults: d))
    }

    func testBlankNameFallsBackToDefault() {
        let d = freshDefaults(#function)
        DeviceName.set("小美的 iPhone", defaults: d)
        DeviceName.set(" 　 ", defaults: d)
        XCTAssertEqual(DeviceName.current(defaults: d, model: "iPad"), "iPad")
        XCTAssertFalse(DeviceName.isCustomized(defaults: d))
    }

    func testShowsDeviceNamesOnlyWithTwoOrMore() {
        XCTAssertFalse(DeviceName.showsDeviceNames(["A", "A", ""]))
        XCTAssertFalse(DeviceName.showsDeviceNames([]))
        XCTAssertTrue(DeviceName.showsDeviceNames(["A", "B"]))
    }
}
