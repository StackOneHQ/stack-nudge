import XCTest

@testable import StackNudgePanelCore

// System Events and iTerm2 share one TCC service, AppleEvents, and a reset clears
// both. These guard the one Automation row and when ⏎ may reset it.
final class PermissionsAutomationTests: XCTestCase {

    func test_grantedOnlyOnceEveryTargetIs() {
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .granted, iTerm: nil), .granted)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .granted, iTerm: .granted), .granted)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .granted, iTerm: .unknown), .unknown)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .unknown, iTerm: .granted), .unknown)
    }

    func test_deniedWhenEitherTargetIs() {
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .granted, iTerm: .denied), .denied)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .denied, iTerm: .granted), .denied)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .denied, iTerm: nil), .denied)
        XCTAssertEqual(Permissions.combinedAutomation(systemEvents: .unknown, iTerm: .denied), .denied)
    }

    // The bug this guards: ⏎ reset AppleEvents every time, so granting one
    // target wiped the other one's grant.
    func test_automationAsksWithoutResettingUnlessDenied() {
        XCTAssertFalse(Permissions.resetsBeforeAsking(.automation, status: .unknown))
        XCTAssertTrue(Permissions.resetsBeforeAsking(.automation, status: .denied))
    }

    func test_accessibilityStillResetsAndNotificationsNever() {
        XCTAssertTrue(Permissions.resetsBeforeAsking(.accessibility, status: .denied))
        XCTAssertFalse(Permissions.resetsBeforeAsking(.notifications, status: .denied))
        XCTAssertFalse(Permissions.resetsBeforeAsking(.notifications, status: .unknown))
    }
}
