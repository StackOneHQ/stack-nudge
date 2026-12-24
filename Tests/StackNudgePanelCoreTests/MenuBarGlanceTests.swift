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

    // The widget's order: the name goes first and the countdown outlives it.
    func testALongBadgeShedsItsNameThenItsCountdownThenClips() {
        func title(_ text: String, others: Int = 0) -> String? {
            let long = ExtensionGlance(id: "cs", label: "Customer Success", text: text,
                                       tone: .danger, trailing: "14m", stale: false)
            return MenuBarController.glanceTitle([long] + (0..<others).map { glance("x\($0)") }, named: true)
        }
        XCTAssertEqual(title("2 DUE"), "2 DUE · 14m")
        XCTAssertEqual(title("2 FIRST RESPONSES DUE"), "2 FIRST RESPONSES DUE")
        // The count is the only sign of the others, so it's never clipped, and
        // it's inside the limit rather than on top of it.
        let clipped = title(String(repeating: "x", count: 80), others: 12)
        XCTAssertEqual(clipped?.hasSuffix("… +12"), true)
        XCTAssertEqual(clipped?.count, MenuBarController.maxGlanceText)
    }

    func testABadgeIsNamedOnlyWhenAnotherExtensionCouldShowOne() {
        let nav = nav(page: true)
        XCTAssertFalse(nav.namesMenuBarGlances)
        nav.menuBarExtensions = ["pylon"]
        XCTAssertFalse(nav.namesMenuBarGlances)
        // A saved id that is no longer installed, or no longer has a badge.
        nav.menuBarExtensions = ["pylon", "radar"]
        XCTAssertFalse(nav.namesMenuBarGlances)
        nav.extensionSettingsPages.append(ExtensionSettingsPage(id: "radar", name: "Radar", keys: []))
        XCTAssertFalse(nav.namesMenuBarGlances)
        nav.extensionSettingsPages[1].hasGlance = true
        XCTAssertTrue(nav.namesMenuBarGlances)
    }

    func testRemovingAnExtensionSwitchesItsBadgeOff() {
        let nav = nav(page: true)
        var saved: [String] = []
        nav.persistMenuBarExtensions = { saved.append($0) }
        nav.menuBarExtensions = ["pylon", "radar"]
        nav.forgetMenuBarExtension("derby")
        XCTAssertEqual(saved, [], "nothing to forget")
        nav.forgetMenuBarExtension("radar")
        XCTAssertEqual(nav.menuBarExtensions, ["pylon"])
        XCTAssertEqual(saved, ["pylon"])
    }

    func testOnlyARemoveThatWorkedIsReported() {
        for (result, expected) in [(Result<String, ExtensionInstaller.Failure>.success("radar"), ["radar"]),
                                   (.failure(.installFailed("no")), [])] {
            let catalog = ExtensionCatalog(fetchCatalogue: { .success([]) }, performInstall: { .success($0.id) },
                                           performRemove: { _ in result }, background: { $0() }, toMain: { $0() },
                                           recordedTiers: { [:] }, recordedSources: { [:] })
            var removed: [String] = []
            catalog.didRemove = { removed.append($0) }
            catalog.remove("radar")
            XCTAssertEqual(removed, expected)
        }
    }

    func testABadgeInTheMenuOpensItsTabExceptFromSetupAndUpdates() {
        let tabs: [PanelMode] = [.events, .sessions, .extensionTab("pylon")]
        func opens(_ id: String, from mode: PanelMode, returningTo: PanelMode = .events) -> Bool {
            PanelController.canOpenExtensionTab(id, mode: mode, permissionsReturnMode: returningTo, orderedTabs: tabs)
        }
        XCTAssertTrue(opens("pylon", from: .sessions))
        XCTAssertTrue(opens("pylon", from: .extensionTab("pylon")))
        XCTAssertFalse(opens("radar", from: .sessions), "its tab has gone")
        XCTAssertFalse(opens("pylon", from: .bootstrap))
        XCTAssertFalse(opens("pylon", from: .updating))
        XCTAssertFalse(opens("pylon", from: .permissions, returningTo: .bootstrap))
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
