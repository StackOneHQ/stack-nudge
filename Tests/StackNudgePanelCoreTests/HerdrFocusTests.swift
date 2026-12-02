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

    private func chain(_ entries: [Int: HerdrFocus.ProcessEntry]) -> (Int) -> HerdrFocus.ProcessEntry? {
        { entries[$0] }
    }

    func testAnAgentUnderHerdrCounts() {
        let lookup = chain([
            500: (ppid: 400, name: "claude"), 400: (ppid: 300, name: "zsh"),
            300: (ppid: 200, name: "herdr"), 200: (ppid: 100, name: "herdr"),
            100: (ppid: 1, name: "ghostty"),
        ])
        XCTAssertTrue(HerdrFocus.isUnderHerdr(pid: 500, lookup: lookup))
        XCTAssertTrue(HerdrFocus.isUnderHerdr(pid: 400, lookup: lookup), "the pane's shell is under herdr too")
    }

    func testAnAgentOutsideHerdrDoesNotCount() {
        let lookup = chain([
            500: (ppid: 400, name: "claude"), 400: (ppid: 300, name: "zsh"),
            300: (ppid: 200, name: "Code Helper"), 200: (ppid: 100, name: "Code"),
            100: (ppid: 1, name: "launchd"),
        ])
        XCTAssertFalse(HerdrFocus.isUnderHerdr(pid: 500, lookup: lookup))
    }

    func testACycleOrAnUnknownProcessStopsTheWalk() {
        let cycle = chain([5: (ppid: 6, name: "a"), 6: (ppid: 5, name: "b")])
        XCTAssertFalse(HerdrFocus.isUnderHerdr(pid: 5, lookup: cycle))
        XCTAssertFalse(HerdrFocus.isUnderHerdr(pid: 99, lookup: chain([:])))
    }

    func testHerdrBeyondTheHopLimitDoesNotCount() {
        var entries: [Int: HerdrFocus.ProcessEntry] = [:]
        for pid in 10..<60 { entries[pid] = (ppid: pid + 1, name: "zsh") }
        entries[60] = (ppid: 1, name: "herdr")
        XCTAssertFalse(HerdrFocus.isUnderHerdr(pid: 10, lookup: chain(entries)))
        XCTAssertTrue(HerdrFocus.isUnderHerdr(pid: 10, maxHops: 64, lookup: chain(entries)))
    }

    // MARK: - Socket

    private final class FakeHerdr {
        let path: String
        private let listener: Int32
        private let lock = NSLock()
        private var seen: [(method: String, params: [String: String])] = []
        private let done = DispatchSemaphore(value: 0)

        var requests: [(method: String, params: [String: String])] {
            lock.lock(); defer { lock.unlock() }
            return seen
        }

        init() {
            path = "/tmp/hf-\(getpid())-\(UInt32.random(in: 0..<UInt32.max)).sock"
            unlink(path)
            listener = socket(AF_UNIX, SOCK_STREAM, 0)
            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let bytes = Array(path.utf8)
            withUnsafeMutableBytes(of: &addr.sun_path) { raw in
                raw.copyBytes(from: bytes)
                raw[bytes.count] = 0
            }
            _ = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            Darwin.listen(listener, 8)
        }

        // closeAtOnce: accept and hang up without reading, as a Herdr that is going away would.
        func start(connections count: Int, closeAtOnce: Bool = false) {
            let listener = self.listener
            Thread.detachNewThread { [self] in
                for _ in 0..<count {
                    let fd = Darwin.accept(listener, nil, nil)
                    guard fd >= 0 else { break }
                    if !closeAtOnce { serve(fd) }
                    close(fd)
                }
                done.signal()
            }
        }

        private func serve(_ fd: Int32) {
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while !data.contains(0x0A) {
                let n = recv(fd, &buffer, buffer.count, 0)
                guard n > 0 else { return }
                data.append(contentsOf: buffer[0..<n])
            }
            guard let obj = try? JSONSerialization.jsonObject(with: data.split(separator: 0x0A)[0]) as? [String: Any],
                  let method = obj["method"] as? String
            else { return }
            lock.lock()
            seen.append((method, obj["params"] as? [String: String] ?? [:]))
            lock.unlock()
            let reply = Array((#"{"id":"x","result":{"pane":{"pane_id":"w5C:p1","tab_id":"w5C:t1","workspace_id":"w5C"},"type":"pane_info"}}"# + "\n").utf8)
            let mid = reply.count / 2
            _ = send(fd, reply, mid, 0)
            Thread.sleep(forTimeInterval: 0.05)
            _ = send(fd, Array(reply[mid...]), reply.count - mid, 0)
        }

        func finish() {
            _ = done.wait(timeout: .now() + 5)
            close(listener)
            unlink(path)
        }
    }

    func testFocusSendsTheFourRequestsInOrderOverTheSocket() {
        let server = FakeHerdr()
        server.start(connections: 4)
        HerdrFocus.focus(HerdrFocus.Target(pane: "w5C:p1", socket: server.path))
        server.finish()
        XCTAssertEqual(server.requests.map(\.method),
                       ["pane.get", "workspace.focus", "tab.focus", "pane.focus"])
        XCTAssertEqual(server.requests.map(\.params), [
            ["pane_id": "w5C:p1"], ["workspace_id": "w5C"], ["tab_id": "w5C:t1"], ["pane_id": "w5C:p1"],
        ])
    }

    func testARefusedSocketReturnsQuickly() {
        let start = Date()
        XCTAssertNil(HerdrFocus.call("/tmp/hf-no-such-\(getpid()).sock", method: "pane.get", params: [:]))
        HerdrFocus.focus(HerdrFocus.Target(pane: "w5C:p1", socket: "/tmp/hf-no-such-\(getpid()).sock"))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1.0)
    }

    func testAServerThatHangsUpDoesNotKillUs() {
        let server = FakeHerdr()
        server.start(connections: 20, closeAtOnce: true)
        for _ in 0..<20 {
            _ = HerdrFocus.call(server.path, method: "pane.get", params: ["pane_id": String(repeating: "x", count: 100_000)])
        }
        server.finish()
    }
}
