import XCTest

@testable import StackNudgePanelCore

// What an extension's focus and open-panel commands resolve to.
final class ExtensionCommandsTests: XCTestCase {

    private func session(_ pid: Int, agent: String = "claude", status: SessionStatus = .active) -> Session {
        Session(id: pid, pid: pid, agent: agent,
                projectPath: "/Users/x/api", projectName: "api",
                terminalPID: 1, terminalApp: "iTerm2", elapsed: "01:00",
                customName: nil, status: status,
                tabId: "w0t0p0", tabName: "a tab", tty: "ttys001",
                claudeSessionID: nil, liveStatus: "idle")
    }

    private func event(kind: NudgeKind = .permission, fifo: String? = "/tmp/a.fifo") -> NudgeEvent {
        NudgeEvent(agent: "claude", kind: kind, title: "Bash", message: "rm -rf build",
                   hasActionButton: true, timestamp: Date(), agentPID: 1,
                   fifoPath: fifo, hookPID: 99)
    }

    func testSessionByHandle() {
        let sessions = [session(4120), session(4121, agent: "codex")]
        XCTAssertEqual(ExtensionCommands.session(for: "codex-4121", in: sessions)?.pid, 4121)
        XCTAssertEqual(ExtensionCommands.session(for: "claude-4120", in: sessions)?.pid, 4120)
        XCTAssertNil(ExtensionCommands.session(for: "claude-4121", in: sessions))
        XCTAssertNil(ExtensionCommands.session(for: "nope", in: sessions))
    }

    func testSessionIgnoresFinishedSessions() {
        let sessions = [session(4120, status: .finished(at: Date()))]
        XCTAssertNil(ExtensionCommands.session(for: "claude-4120", in: sessions))
    }

    func testPanelTargetAllowsListOnly() {
        XCTAssertEqual(ExtensionCommands.panelTarget(for: "usage")?.mode, .usage)
        XCTAssertEqual(ExtensionCommands.panelTarget(for: "events")?.mode, .events)
        XCTAssertEqual(ExtensionCommands.panelTarget(for: "sessions")?.mode, .sessions)
        XCTAssertNil(ExtensionCommands.panelTarget(for: "usage")?.category)
        XCTAssertNil(ExtensionCommands.panelTarget(for: "settings"))
        XCTAssertNil(ExtensionCommands.panelTarget(for: ""))
    }

    func testSettingsIntegrationsTarget() {
        let target = ExtensionCommands.panelTarget(for: "settings/integrations")
        XCTAssertEqual(target?.mode, .settings)
        XCTAssertEqual(target?.category, .integrations)
    }

    func testUnknownSettingsCategoryRefused() {
        XCTAssertNil(ExtensionCommands.panelTarget(for: "settings/voice"))
        XCTAssertNil(ExtensionCommands.panelTarget(for: "settings/"))
    }

    func testOpenPanelRefusedWhileEditingOrOnAFlowScreen() {
        XCTAssertNil(ExtensionCommands.openPanelRefusal(mode: .events, escapeCancels: false))
        XCTAssertNil(ExtensionCommands.openPanelRefusal(mode: .settings, escapeCancels: false))
        XCTAssertNotNil(ExtensionCommands.openPanelRefusal(mode: .settings, escapeCancels: true))
        for mode: PanelMode in [.bootstrap, .updateConfirm, .updating, .postUpdate, .uninstall] {
            XCTAssertNotNil(ExtensionCommands.openPanelRefusal(mode: mode, escapeCancels: false), "\(mode)")
        }
    }

    func testActionsOffRefusesFocus() {
        XCTAssertEqual(ExtensionCommands.actionsRefusal(.focus, actionsOn: false), "extension actions are off")
    }

    func testActionsOffRefusesOpenPanel() {
        XCTAssertEqual(ExtensionCommands.actionsRefusal(.openPanel, actionsOn: false), "extension actions are off")
    }

    func testActionsOnAllowsBoth() {
        XCTAssertNil(ExtensionCommands.actionsRefusal(.focus, actionsOn: true))
        XCTAssertNil(ExtensionCommands.actionsRefusal(.openPanel, actionsOn: true))
    }

    func testExtensionActionsDefaultToOff() {
        XCTAssertFalse(PanelNav().extensionActionsEnabled)
        XCTAssertEqual(SettingsRegistry.spec("STACKNUDGE_EXTENSION_ACTIONS")?.label, "Let extensions control StackNudge")
    }
}
