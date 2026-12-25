import XCTest
@testable import CleanerEngine

final class DeviceSupportTests: XCTestCase {
    func testTheNewestVersionOfEachDeviceStays() {
        // Sorted by name, "iPhone9,1 15.8" would win and the current phone would lose
        // its symbols.
        let names = [
            "iPhone17,1 26.1 (23B85)", "iPhone17,1 26.0.1 (23A355)", "iPhone17,1 18.7 (22H20)",
            "iPhone9,1 15.8 (19H370)",
        ]
        XCTAssertEqual(DeviceSupport.outdated(in: names), ["iPhone17,1 18.7 (22H20)", "iPhone17,1 26.0.1 (23A355)"])
    }

    func testFoldersFromOlderXcodesCompareByVersion() {
        XCTAssertEqual(DeviceSupport.outdated(in: ["17.5.1 (21F90)", "9.3 (13E233)", "17.10 (21X1)"]),
                       ["17.5.1 (21F90)", "9.3 (13E233)"])
    }

    func testABetaAndItsReleaseBothStay() {
        // One version number, two builds, and no way to tell which one a device runs.
        XCTAssertEqual(DeviceSupport.outdated(in: [
            "iPhone17,1 26.2 (23C5027f)", "iPhone17,1 26.2 (23C55)", "iPhone17,1 26.1 (23B85)",
        ]), ["iPhone17,1 26.1 (23B85)"])
    }

    func testOtherFilesAreNeverOffered() {
        XCTAssertEqual(DeviceSupport.outdated(in: [".DS_Store", "notes", "backup copy", "26.0 (23A1)"]), [])
    }

    func testSimulatorsCarryTheirSystemAndLastUse() throws {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-26-1":[
          {"udid":"6F9B26B4-3E36-4A1B-9F0A-111111111111","name":"iPhone 17","state":"Shutdown","isAvailable":true,"lastBootedAt":"2026-09-01T10:00:00Z"},
          {"udid":"6F9B26B4-3E36-4A1B-9F0A-222222222222","name":"iPad","state":"Booted","isAvailable":true},
          {"udid":"6F9B26B4-3E36-4A1B-9F0A-333333333333","name":"iPhone 12","state":"Shutdown","isAvailable":false},
          {"udid":"../../Documents","name":"bad","state":"Shutdown"}]}}
        """
        let devices = SimulatorHelper.parse(Data(json.utf8))
        XCTAssertEqual(devices.map(\.name), ["iPhone 17, iOS 26.1", "iPad, iOS 26.1", "iPhone 12, iOS 26.1"])
        XCTAssertEqual(devices.map(\.isBooted), [false, true, false])
        XCTAssertEqual(devices.map(\.isAvailable), [true, true, false])
        XCTAssertNotNil(devices[0].lastBooted)
    }
}
