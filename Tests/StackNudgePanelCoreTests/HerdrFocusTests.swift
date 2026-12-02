import XCTest

@testable import StackNudgePanelCore

final class HerdrFocusTests: XCTestCase {

    func testReadsThePaneAndSocketFromTheAgentsEnvironment() {
        let ps = "4242 claude --resume HERDR_PANE_ID=w5C:p1 TERM=xterm HERDR_SOCKET_PATH=/Users/a/.config/herdr/herdr.sock\n"
        XCTAssertEqual(HerdrFocus.parse(psOutput: ps, pid: 4242),
                       HerdrFocus.Target(pane: "w5C:p1", socket: "/Users/a/.config/herdr/herdr.sock"))
    }

    func testOutsideHerdrThereIsNoTarget() {
        XCTAssertNil(HerdrFocus.parse(psOutput: "4242 claude TERM_SESSION_ID=abc\n", pid: 4242))
        XCTAssertNil(HerdrFocus.parse(psOutput: "4242 claude HERDR_PANE_ID=w5C:p1\n", pid: 4242),
                     "a pane without a socket can't be focused")
    }

    func testFocusesTheWorkspaceAndTabBeforeThePane() {
        let reply = Data(#"{"id":"x","result":{"pane":{"pane_id":"w5C:p1","tab_id":"w5C:t1","workspace_id":"w5C"},"type":"pane_info"}}"#.utf8)
        let place = HerdrFocus.location(fromReply: reply)
        let calls = HerdrFocus.requests(pane: "w5C:p1", workspace: place.workspace, tab: place.tab)
        XCTAssertEqual(calls.map(\.0), ["workspace.focus", "tab.focus", "pane.focus"])
        XCTAssertEqual(calls.map(\.1), [["workspace_id": "w5C"], ["tab_id": "w5C:t1"], ["pane_id": "w5C:p1"]])
    }

    func testAnUnreadableReplyStillFocusesThePane() {
        let place = HerdrFocus.location(fromReply: Data("not json".utf8))
        XCTAssertEqual(HerdrFocus.requests(pane: "w5C:p1", workspace: place.workspace, tab: place.tab).map(\.0),
                       ["pane.focus"])
    }
}
