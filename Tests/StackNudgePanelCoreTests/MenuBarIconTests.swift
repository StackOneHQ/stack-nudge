import XCTest

@testable import StackNudgePanelCore

@MainActor
final class MenuBarIconTests: XCTestCase {

    // A template is what makes macOS draw it like the icons around it. Drawn
    // green by default, and wherever no style is asked for (the tab strip).
    func testOnlyMonochromeIsATemplate() {
        XCTAssertFalse(MenuBarController.brandMarkImage().isTemplate)
        XCTAssertFalse(MenuBarController.brandMarkImage(style: .color).isTemplate)
        XCTAssertTrue(MenuBarController.brandMarkImage(style: .monochrome).isTemplate)
        XCTAssertEqual(MenuBarController.brandMarkImage(style: .monochrome).size,
                       MenuBarController.brandMarkImage(style: .color).size)
    }

    // It isn't the pill's, so it stays usable whichever floating widget is on.
    func testTheRowPicksAndSaves() {
        let nav = PanelNav()
        var saved: [MenuBarIconStyle] = []
        nav.persistMenuBarIcon = { saved.append($0) }
        nav.settingsCategory = .appearance
        nav.settingsDetailFocused = true
        nav.selectedSettingIndex = nav.index(of: .menuBarIcon)
        XCTAssertEqual(nav.selectedRow, .menuBarIcon)

        nav.cycleForward()
        XCTAssertEqual(nav.menuBarIcon, .color, "arrows never change a setting on their own")
        nav.activate()
        nav.cycleForward()
        XCTAssertEqual(nav.menuBarIcon, .monochrome)
        nav.cycleForward()
        XCTAssertEqual(nav.menuBarIcon, .color)
        XCTAssertEqual(saved, [.monochrome, .color])
    }

    func testAnMCPClientCanSetIt() {
        let nav = PanelNav()
        var saved: [MenuBarIconStyle] = []
        nav.persistMenuBarIcon = { saved.append($0) }
        nav.mcpWritesEnabled = true
        guard case .success(let setting) = SettingsRegistry.write(key: MenuBarIconStyle.configKey, raw: "monochrome", nav: nav) else {
            return XCTFail("refused")
        }
        XCTAssertEqual(setting.value, .string("monochrome"))
        XCTAssertEqual(saved, [.monochrome])
        guard case .failure = SettingsRegistry.write(key: MenuBarIconStyle.configKey, raw: "pink", nav: nav) else {
            return XCTFail("took an unknown style")
        }
    }
}
