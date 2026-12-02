import XCTest

@testable import StackNudgePanelCore

final class CompanionMenuOptionTests: XCTestCase {

    func testDebugIsHiddenUnlessOptionIsHeld() {
        XCTAssertTrue(CompanionMenu.isDebugHidden(optionHeld: false))
        XCTAssertFalse(CompanionMenu.isDebugHidden(optionHeld: true))
    }

    @MainActor
    func testApplyOptionTogglesOnlyTheTaggedItem() {
        let menu = NSMenu()
        let other = NSMenuItem(title: "Other", action: nil, keyEquivalent: "")
        let debug = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        debug.tag = CompanionMenu.optionOnlyTag
        menu.addItem(other)
        menu.addItem(debug)
        CompanionMenu.applyOption(true, to: menu)
        XCTAssertFalse(debug.isHidden)
        CompanionMenu.applyOption(false, to: menu)
        XCTAssertTrue(debug.isHidden)
        XCTAssertFalse(other.isHidden)
    }

    func testTheSeparatorUnderDebugHidesWithItWhenNothingElseSitsAbove() {
        XCTAssertEqual(CompanionMenu.debugSeparator(companionEnabled: true, hasDebugEntries: true), .always)
        XCTAssertEqual(CompanionMenu.debugSeparator(companionEnabled: true, hasDebugEntries: false), .always)
        XCTAssertEqual(CompanionMenu.debugSeparator(companionEnabled: false, hasDebugEntries: true), .optionOnly)
        XCTAssertEqual(CompanionMenu.debugSeparator(companionEnabled: false, hasDebugEntries: false), .none)
    }
}
