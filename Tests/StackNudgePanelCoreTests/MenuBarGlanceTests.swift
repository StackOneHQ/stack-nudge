import XCTest

@testable import StackNudgePanelCore

// An extension's urgent badge beside the menu bar icon: which ones, and what
// they say.
@MainActor
final class MenuBarGlanceTests: XCTestCase {

    private func glance(_ id: String, _ tone: ExtensionDocument.Tone = .warning, text: String = "2 DUE",
                        trailing: String? = "14m", stale: Bool = false) -> ExtensionGlance {
        ExtensionGlance(id: id, label: id.capitalized, text: text, tone: tone, trailing: trailing, stale: stale)
    }

    private func nav(page hasGlance: Bool) -> PanelNav {
        let nav = PanelNav()
        nav.persistMenuBarExtensions = { _ in }
        nav.installedExtensions = [
            ExtensionRow(id: "pylon", name: "Pylon", description: "", installedVersion: "1.0.0",
                         availableVersion: nil, refusedReason: nil, requires: [], config: []),
        ]
        nav.extensionSettingsPages = [ExtensionSettingsPage(id: "pylon", name: "Pylon", keys: [], hasGlance: hasGlance)]
        return nav
    }

    func testTheTitleNamesTheMostSevereAndCountsTheRest() {
        XCTAssertNil(MenuBarController.glanceTitle([], named: true))
        XCTAssertEqual(MenuBarController.glanceTitle([glance("pylon")], named: true), "Pylon 2 DUE · 14m")
        XCTAssertEqual(MenuBarController.glanceTitle([glance("pylon")], named: false), "2 DUE · 14m")
        XCTAssertEqual(MenuBarController.glanceTitle([glance("radar"), glance("pylon", .danger, text: "1 LATE", trailing: nil)], named: true),
                       "Pylon 1 LATE +1")
    }

    // The count has to survive the clip: it is the only sign of the others.
    func testALongBadgeIsClippedButKeepsTheCount() {
        let title = MenuBarController.glanceTitle([glance("pylon", text: String(repeating: "x", count: 80)), glance("radar")], named: true)
        XCTAssertEqual(title?.hasSuffix("… +1"), true)
        XCTAssertEqual(title?.count, MenuBarController.maxGlanceText + 3)
    }

    func testTheTooltipListsPromptsThenEveryBadge() {
        XCTAssertNil(MenuBarController.tooltip(pendingPrompts: 0, glances: []))
        XCTAssertEqual(MenuBarController.tooltip(pendingPrompts: 1, glances: []), "1 prompt waiting for you")
        XCTAssertEqual(MenuBarController.tooltip(pendingPrompts: 2, glances: [glance("pylon"), glance("radar", trailing: nil, stale: true)]),
                       "2 prompts waiting for you\nPylon: 2 DUE, 14m\nRadar: 2 DUE, not refreshed lately")
    }

    func testOnlySwitchedOnExtensionsReachTheMenuBar() {
        let nav = nav(page: true)
        nav.extensionGlances = [glance("pylon"), glance("radar")]
        XCTAssertEqual(nav.menuBarGlances, [], "off by default")
        nav.menuBarExtensions = ["pylon"]
        XCTAssertEqual(nav.menuBarGlances.map(\.id), ["pylon"])
    }

    func testTheRowIsOnlyOnThePageOfAnExtensionWithAGlance() {
        XCTAssertEqual(nav(page: true).rows(in: .extensionPage("pylon")), [.extensionMenuBar("pylon"), .extensionRemove("pylon")])
        XCTAssertEqual(nav(page: false).rows(in: .extensionPage("pylon")), [.extensionRemove("pylon")])
    }

    // Through the real entry point, since activate() ends in a default: that
    // a forgotten row falls into.
    func testActivatingTheRowFlipsAndSavesIt() {
        let nav = nav(page: true)
        var saved: [String] = []
        nav.persistMenuBarExtensions = { saved.append($0) }
        nav.menuBarExtensions = ["away"]
        nav.settingsCategory = .extensionPage("pylon")
        nav.settingsDetailFocused = true
        nav.selectedSettingIndex = nav.index(of: .extensionMenuBar("pylon"))
        XCTAssertFalse(nav.selectedRowIsPicker)
        nav.cycleForward()
        XCTAssertEqual(saved, [], "arrows never change a setting on their own")
        nav.activate()
        XCTAssertEqual(nav.menuBarExtensions, ["away", "pylon"])
        nav.activate()
        XCTAssertEqual(nav.menuBarExtensions, ["away"])
        XCTAssertEqual(saved, ["away,pylon", "away"])
    }

    func testTheSavedListDropsWhatIsNotAnID() {
        XCTAssertEqual(PanelNav.parseMenuBarExtensions(nil), [])
        XCTAssertEqual(PanelNav.parseMenuBarExtensions(" pylon, my-ext ,,Bad Id"), ["pylon", "my-ext"])
    }
}
