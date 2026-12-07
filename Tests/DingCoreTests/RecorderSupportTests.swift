import XCTest
@testable import DingCore

final class RecorderSupportTests: DingCoreTestCase {
    private func os(_ major: Int, _ minor: Int, _ patch: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: patch)
    }

    func testAvailability() {
        XCTAssertEqual(RecorderAvailability.check(osVersion: os(14, 3, 9), isAppleSilicon: true), .needsNewerMacOS)
        XCTAssertEqual(RecorderAvailability.check(osVersion: os(14, 4, 0), isAppleSilicon: true), .available)
        XCTAssertEqual(RecorderAvailability.check(osVersion: os(15, 0, 0), isAppleSilicon: true), .available)
        XCTAssertEqual(RecorderAvailability.check(osVersion: os(13, 0, 0), isAppleSilicon: false), .needsAppleSilicon)
        XCTAssertEqual(RecorderAvailability.check(osVersion: os(15, 0, 0), isAppleSilicon: false), .needsAppleSilicon)
    }

    func testMessages() {
        XCTAssertNil(RecorderAvailability.available.message)
        XCTAssertEqual(RecorderAvailability.needsNewerMacOS.message, "Meeting notes need macOS 14.4 or later.")
        XCTAssertEqual(RecorderAvailability.needsAppleSilicon.message, "Meeting notes need a Mac with Apple silicon.")
    }
}
