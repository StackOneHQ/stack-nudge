import XCTest

@testable import StackNudgePanelCore

// What a trusted extension's answer, focus and open-panel commands resolve to.
final class ExtensionCommandsTests: XCTestCase {

    private func session(_ pid: Int, agent: String = "claude") -> Session {
        Session(id: pid, pid: pid, agent: agent,
                projectPath: "/Users/x/api", projectName: "api",
                terminalPID: 1, terminalApp: "iTerm2", elapsed: "01:00",
                customName: nil, status: .active,
                tabId: "w0t0p0", tabName: "a tab", tty: "ttys001",
                claudeSessionID: nil, liveStatus: "idle")
    }

    private func event(kind: NudgeKind = .permission, fifo: String? = "/tmp/a.fifo") -> NudgeEvent {
        NudgeEvent(agent: "claude", kind: kind, title: "Bash", message: "rm -rf build",
                   hasActionButton: true, timestamp: Date(), agentPID: 1,
                   fifoPath: fifo, hookPID: 99)
    }

    func testAnswerWritesForBlockingPrompt() {
        let prompt = event()
        let outcome = ExtensionCommands.answerOutcome(promptID: prompt.id.uuidString,
                                                      events: [event(), prompt],
                                                      isBlocking: { _ in true })
        XCTAssertEqual(outcome, .write(eventID: prompt.id, fifo: "/tmp/a.fifo"))
    }

    func testAnswerRefusedWhenResolved() {
        let prompt = event()
        let outcome = ExtensionCommands.answerOutcome(promptID: prompt.id.uuidString,
                                                      events: [prompt], isBlocking: { _ in false })
        guard case .refused = outcome else { return XCTFail("expected refused, got \(outcome)") }
    }

    func testAnswerRefusedForUnknownID() {
        let outcome = ExtensionCommands.answerOutcome(promptID: UUID().uuidString,
                                                      events: [event()], isBlocking: { _ in true })
        guard case .refused = outcome else { return XCTFail("expected refused, got \(outcome)") }
    }

    func testAnswerRefusedForStopEvent() {
        let stop = event(kind: .stop)
        let outcome = ExtensionCommands.answerOutcome(promptID: stop.id.uuidString,
                                                      events: [stop], isBlocking: { _ in true })
        guard case .refused = outcome else { return XCTFail("expected refused, got \(outcome)") }
    }

    func testAnswerRefusedForFeedEvent() {
        let feed = NudgeEvent.feed(source: .extension, tag: nil, title: "x", message: "y")
        let outcome = ExtensionCommands.answerOutcome(promptID: feed.id.uuidString,
                                                      events: [feed], isBlocking: { _ in true })
        guard case .refused = outcome else { return XCTFail("expected refused, got \(outcome)") }
    }

    func testSessionByHandle() {
        let sessions = [session(4120), session(4121, agent: "codex")]
        XCTAssertEqual(ExtensionCommands.session(for: "codex-4121", in: sessions)?.pid, 4121)
        XCTAssertEqual(ExtensionCommands.session(for: "claude-4120", in: sessions)?.pid, 4120)
        XCTAssertNil(ExtensionCommands.session(for: "claude-4121", in: sessions))
        XCTAssertNil(ExtensionCommands.session(for: "nope", in: sessions))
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

    func testAnswerRecordNamesTheRepo() {
        let record = ExtensionCommands.answerRecord(extensionID: "keypad", name: "Keypad",
                                                    decision: .allow, prompt: event(), repo: "api")
        XCTAssertEqual(record.title, "Keypad allowed Bash in api")
        XCTAssertEqual(record.source, .extension)
        XCTAssertEqual(record.extensionID, "keypad")
        XCTAssertEqual(record.severity, .info)
    }

    func testAnswerRecordWithoutARepo() {
        let record = ExtensionCommands.answerRecord(extensionID: "keypad", name: "Keypad",
                                                    decision: .deny, prompt: event(), repo: nil)
        XCTAssertEqual(record.title, "Keypad denied Bash")
    }

    func testOpenPanelRefusedWhileEditingOrOnAFlowScreen() {
        XCTAssertNil(ExtensionCommands.openPanelRefusal(mode: .events, escapeCancels: false))
        XCTAssertNil(ExtensionCommands.openPanelRefusal(mode: .settings, escapeCancels: false))
        XCTAssertNotNil(ExtensionCommands.openPanelRefusal(mode: .settings, escapeCancels: true))
        for mode: PanelMode in [.bootstrap, .updateConfirm, .updating, .postUpdate, .uninstall] {
            XCTAssertNotNil(ExtensionCommands.openPanelRefusal(mode: mode, escapeCancels: false), "\(mode)")
        }
    }
}
