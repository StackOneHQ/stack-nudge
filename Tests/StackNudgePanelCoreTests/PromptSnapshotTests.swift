import XCTest

@testable import StackNudgePanelCore

// The prompt shape `event:nudge` sends, and the changes a listener is sent.
final class PromptSnapshotTests: XCTestCase {

    private func session(_ pid: Int, claudeID: String? = nil) -> Session {
        Session(id: pid, pid: pid, agent: "claude",
                projectPath: "/Users/x/api", projectName: "api",
                terminalPID: 1, terminalApp: "iTerm2", elapsed: "01:00",
                customName: nil, status: .active,
                tabId: "w0t0p0", tabName: "a tab", tty: "ttys001",
                claudeSessionID: claudeID, liveStatus: "idle")
    }

    private func prompt(pid: Int? = nil, claudeID: String? = nil, kind: NudgeKind = .permission,
                        at: Date = Date(timeIntervalSince1970: 1_800_000_000.7)) -> NudgeEvent {
        NudgeEvent(agent: "claude", kind: kind, title: "Bash", message: "rm -rf build",
                   hasActionButton: true, timestamp: at, agentPID: pid,
                   fifoPath: "/tmp/secret.fifo", hookPID: 99, claudeSessionID: claudeID,
                   transcriptPath: "/tmp/transcript.jsonl")
    }

    func testListsOnlyPermissionPrompts() {
        let feed = NudgeEvent.feed(source: .script, tag: nil, title: "x", message: "y")
        let list = PromptSnapshot.list(events: [prompt(pid: 1), prompt(pid: 1, kind: .stop), feed],
                                       sessions: [session(1)], isBlocking: { _ in true })
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].title, "Bash")
        XCTAssertEqual(list[0].detail, "rm -rf build")
    }

    func testMatchesSessionByPidThenClaudeSession() {
        let byPid = prompt(pid: 1, claudeID: "c-2")
        let byClaude = prompt(claudeID: "c-2")
        let none = prompt(pid: 9)
        let list = PromptSnapshot.list(events: [byPid, byClaude, none],
                                       sessions: [session(1), session(2, claudeID: "c-2")],
                                       isBlocking: { _ in true })
        XCTAssertEqual(list.map(\.session), ["claude-1", "claude-2", nil])
        XCTAssertEqual(list[0].id, byPid.id.uuidString)
    }

    func testAnswerableFollowsIsBlocking() {
        XCTAssertTrue(PromptSnapshot.list(events: [prompt()], sessions: [], isBlocking: { _ in true })[0].answerable)
        XCTAssertFalse(PromptSnapshot.list(events: [prompt()], sessions: [], isBlocking: { _ in false })[0].answerable)
    }

    func testGoneBecomesResolved() {
        let a = PromptSnapshot.list(events: [prompt(pid: 1)], sessions: [session(1)], isBlocking: { _ in true })
        XCTAssertEqual(PromptSnapshot.changes(from: [], to: a), a)
        XCTAssertTrue(PromptSnapshot.changes(from: a, to: a).isEmpty)
        let gone = PromptSnapshot.changes(from: a, to: [])
        XCTAssertEqual(gone.map(\.id), a.map(\.id))
        XCTAssertEqual(gone.map(\.resolved), [true])
        XCTAssertEqual(gone[0].fields["state"], .string("resolved"))
        XCTAssertTrue(PromptSnapshot.changes(from: gone, to: []).isEmpty)
    }

    func testSubSecondTimeIsNotAChange() {
        let early = PromptSnapshot.list(events: [prompt(at: Date(timeIntervalSince1970: 1_800_000_000.2))],
                                        sessions: [], isBlocking: { _ in true })[0]
        XCTAssertEqual(early.fields["since"], .int(1_800_000_000))
    }

    func testFieldsNeverCarryFifoPath() {
        let fields = PromptSnapshot.list(events: [prompt(pid: 1)], sessions: [session(1)],
                                         isBlocking: { _ in true })[0].fields
        let allowed: Set<String> = ["prompt", "agent", "title", "detail", "since", "answerable", "state", "session"]
        XCTAssertTrue(Set(fields.keys).isSubset(of: allowed))
        XCTAssertEqual(fields["state"], .string("waiting"))
        XCTAssertEqual(fields["answerable"], .bool(true))
        XCTAssertNil(PromptSnapshot.list(events: [prompt()], sessions: [], isBlocking: { _ in true })[0].fields["session"])
    }
}
