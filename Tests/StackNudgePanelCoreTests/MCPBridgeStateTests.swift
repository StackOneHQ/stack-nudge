import Darwin
import XCTest
@testable import StackNudgePanelCore

final class MCPBridgeStateTests: XCTestCase {

    private func line(_ object: [String: Any]) -> Data { MCPProtocol.encode(object)! }
    private func parse(_ data: Data) -> [String: Any] { MCPProtocol.parse(data)! }

    private let initialize: [String: Any] = ["jsonrpc": "2.0", "id": 0, "method": "initialize",
                                             "params": ["protocolVersion": "2025-06-18",
                                                        "clientInfo": ["name": "claude-code"]]]
    private let initialized: [String: Any] = ["jsonrpc": "2.0", "method": "notifications/initialized"]
    private let hello: [String: Any] = ["type": "hello", "parentPid": 1]

    // A client that shook hands with the app before it went away.
    private func handshaken() -> MCPBridgeState {
        var state = MCPBridgeState()
        _ = state.connected(hello: hello)
        _ = state.fromClient(line(initialize))
        _ = state.fromApp(line(["jsonrpc": "2.0", "id": 0, "result": [:] as [String: Any]]))
        _ = state.fromClient(line(initialized))
        return state
    }

    func testAFirstConnectionSendsOnlyTheHello() {
        var state = MCPBridgeState()
        let actual = state.connected(hello: hello)
        XCTAssertEqual(actual.toApp.map(parse).map { $0["type"] as? String }, ["hello"])
        XCTAssertTrue(actual.toClient.isEmpty)
    }

    func testAReconnectReplaysTheHandshakeAndSubscriptions() {
        var state = handshaken()
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 1, "method": "resources/subscribe",
                                   "params": ["uri": MCPSession.settingsURI]]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 2, "method": "resources/subscribe",
                                   "params": ["uri": MCPSession.sessionsURI]]))
        _ = state.fromApp(line(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]]))
        _ = state.fromApp(line(["jsonrpc": "2.0", "id": 2, "result": [:] as [String: Any]]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 3, "method": "resources/unsubscribe",
                                   "params": ["uri": MCPSession.sessionsURI]]))
        _ = state.disconnected()

        let actual = state.connected(hello: hello).toApp.map(parse)

        XCTAssertEqual(actual.map { ($0["method"] as? String) ?? ($0["type"] as? String) },
                       ["hello", "initialize", "notifications/initialized", "resources/subscribe"])
        XCTAssertEqual((actual[1]["params"] as? [String: Any])?["protocolVersion"] as? String, "2025-06-18")
        XCTAssertEqual((actual[3]["params"] as? [String: Any])?["uri"] as? String, MCPSession.settingsURI)
        XCTAssertTrue((actual[1]["id"] as? String)?.hasPrefix(MCPBridgeState.replayIDPrefix) ?? false)
    }

    func testTheAppsAnswersToAReplayStayWithTheBridge() {
        var state = handshaken()
        _ = state.disconnected()
        let replayed = state.connected(hello: hello).toApp.map(parse)
        let replayID = replayed[1]["id"]!

        let actual = state.fromApp(line(["jsonrpc": "2.0", "id": replayID, "result": [:] as [String: Any]]))

        XCTAssertNil(actual)
        XCTAssertNotNil(state.fromApp(line(["jsonrpc": "2.0", "id": 7, "result": [:] as [String: Any]])))
    }

    func testAReconnectTellsTheClientItsListsChanged() {
        var state = handshaken()
        _ = state.disconnected()

        let actual = state.connected(hello: hello).toClient.map(parse).map { $0["method"] as? String }

        XCTAssertEqual(actual, ["notifications/tools/list_changed", "notifications/resources/list_changed"])
    }

    func testADropAnswersEveryRequestTheAppTookWithIt() {
        var state = handshaken()
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "notify"]]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": "five", "method": "tools/list"]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 6, "method": "tools/list"]))
        _ = state.fromApp(line(["jsonrpc": "2.0", "id": 6, "result": [:] as [String: Any]]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 8, "method": "tools/call"]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": 8]]))

        let actual = state.disconnected().map(parse)

        XCTAssertEqual(actual.map { $0["id"] as? Int }, [4, nil])
        XCTAssertEqual(actual[1]["id"] as? String, "five")
        XCTAssertEqual((actual[0]["error"] as? [String: Any])?["message"] as? String, MCPBridgeState.droppedRequest)
        XCTAssertTrue(state.disconnected().isEmpty)
    }

    func testWhileTheAppIsAwayTheBridgeAnswers() {
        var state = handshaken()
        _ = state.disconnected()

        let call = state.fromClient(line(["jsonrpc": "2.0", "id": 9, "method": "tools/call"]))
        let note = state.fromClient(line(initialized))

        guard case .answer(let reply) = call else { return XCTFail("expected an answer, got \(call)") }
        XCTAssertEqual((parse(reply)["error"] as? [String: Any])?["message"] as? String, MCPBridge.notRunning)
        guard case .drop = note else { return XCTFail("expected a drop, got \(note)") }
    }

    func testASubscribeTheAppRefusesIsNotReplayed() {
        var state = handshaken()
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 1, "method": "resources/subscribe",
                                   "params": ["uri": "stacknudge://nope"]]))
        _ = state.fromApp(line(MCPProtocol.error(id: 1, code: MCPProtocol.invalidParams, message: "Unknown resource")))
        _ = state.disconnected()

        let actual = state.connected(hello: hello).toApp.map(parse).compactMap { $0["method"] as? String }

        XCTAssertFalse(actual.contains("resources/subscribe"))
    }

    func testAnUnsubscribeBeforeTheAppAnswersTheSubscribeWins() {
        var state = handshaken()
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 1, "method": "resources/subscribe",
                                   "params": ["uri": MCPSession.settingsURI]]))
        _ = state.fromClient(line(["jsonrpc": "2.0", "id": 2, "method": "resources/unsubscribe",
                                   "params": ["uri": MCPSession.settingsURI]]))
        _ = state.fromApp(line(["jsonrpc": "2.0", "id": 1, "result": [:] as [String: Any]]))
        _ = state.disconnected()

        let actual = state.connected(hello: hello).toApp.map(parse).compactMap { $0["method"] as? String }

        XCTAssertFalse(actual.contains("resources/subscribe"))
    }

    func testASubscribeTakenWhileTheAppIsAwayIsSentWhenItOpens() {
        var state = MCPBridgeState()
        _ = state.fromClient(line(initialize))
        let answered = state.fromClient(line(["jsonrpc": "2.0", "id": 1, "method": "resources/subscribe",
                                              "params": ["uri": MCPSession.settingsURI]]))

        let actual = state.connected(hello: hello).toApp.map(parse).filter { $0["method"] as? String == "resources/subscribe" }

        guard case .answer(let reply) = answered else { return XCTFail("expected an answer, got \(answered)") }
        XCTAssertNotNil(parse(reply)["result"])
        XCTAssertEqual(actual.compactMap { ($0["params"] as? [String: Any])?["uri"] as? String }, [MCPSession.settingsURI])
    }

    // The app was closed when the client started: the bridge shook hands
    // itself, and the app hears the same handshake when it opens.
    func testAHandshakeTheBridgeAnsweredIsReplayedWhenTheAppOpens() {
        var state = MCPBridgeState()
        let answered = state.fromClient(line(initialize))
        _ = state.fromClient(line(initialized))

        let actual = state.connected(hello: hello)

        guard case .answer(let reply) = answered else { return XCTFail("expected an answer, got \(answered)") }
        let capabilities = (parse(reply)["result"] as? [String: Any])?["capabilities"] as? [String: Any]
        XCTAssertEqual((capabilities?["tools"] as? [String: Any])?["listChanged"] as? Bool, true)
        XCTAssertEqual(actual.toApp.map(parse).compactMap { $0["method"] as? String },
                       ["initialize", "notifications/initialized"])
        XCTAssertEqual(actual.toClient.count, 2)
    }
}

// A real bridge over a real socket, with the app's server stopped and started
// again under it.
final class MCPBridgeReconnectTests: XCTestCase {

    private final class Pipe {
        let read: Int32
        let write: Int32
        init() {
            var fds: [Int32] = [0, 0]
            precondition(pipe(&fds) == 0)
            read = fds[0]
            write = fds[1]
        }
    }

    private func send(_ object: [String: Any], to fd: Int32) {
        let data = MCPProtocol.encode(object)!
        _ = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress!, data.count) }
    }

    // What the bridge writes to its client, read on its own thread so a
    // broken bridge fails the test within seconds rather than hanging it.
    private final class Output {
        private let lock = NSLock()
        private let arrived = DispatchSemaphore(value: 0)
        private var lines: [[String: Any]] = []

        init(fd: Int32) {
            Thread { [self] in
                var reader = MCPLineReader(fd: fd)
                while let line = reader.next() {
                    guard let message = MCPProtocol.parse(line) else { continue }
                    lock.lock()
                    lines.append(message)
                    lock.unlock()
                    arrived.signal()
                }
                close(fd)
            }.start()
        }

        func next(where matches: ([String: Any]) -> Bool) -> [String: Any]? {
            while arrived.wait(timeout: .now() + 5) == .success {
                lock.lock()
                let message = lines.removeFirst()
                lock.unlock()
                if matches(message) { return message }
            }
            return nil
        }
    }

    // An app that accepts one bridge and never reads from it. Darwin's names
    // are spelled out because XCTestCase, an NSObject, has its own bind.
    // accept gives up after a few seconds, so a bridge that never connects
    // fails the test rather than hanging the run.
    private func listen(at path: String) throws -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            path.utf8CString.withUnsafeBytes { src in _ = memcpy(dst.baseAddress, src.baseAddress, src.count) }
        }
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(bound, 0)
        XCTAssertEqual(Darwin.listen(fd, 1), 0)
        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        return fd
    }

    // The app stops reading while it writes back: the bridge still passes on
    // everything the app writes, though its own writes to the app are stuck.
    func testAWriteTheAppWontReadDoesntStopItsAnswers() throws {
        let path = "/tmp/sn-mcp-\(UUID().uuidString.prefix(8)).sock"
        let listener = try listen(at: path)
        defer { close(listener); unlink(path) }
        let clientIn = Pipe()
        let clientOut = Pipe()
        Thread {
            _ = MCPBridge.run(socketPath: path, input: clientIn.read, output: clientOut.write,
                              hello: ["type": "hello", "parentPid": 1])
            close(clientIn.read)
            close(clientOut.write)
        }.start()
        let output = Output(fd: clientOut.read)
        let app = Darwin.accept(listener, nil, nil)
        XCTAssertGreaterThanOrEqual(app, 0, "the bridge never connected")
        guard app >= 0 else {
            close(clientIn.write)
            return
        }
        defer { close(app) }
        let padding = String(repeating: "x", count: 64 * 1024)
        let lines = 40

        // Well past what a socket buffers in either direction.
        Thread { [self] in
            for index in 0..<lines {
                send(["jsonrpc": "2.0", "id": index, "method": "tools/call", "params": ["pad": padding]], to: clientIn.write)
            }
        }.start()
        Thread.sleep(forTimeInterval: 0.5)
        Thread { [self] in
            for index in 0..<lines {
                send(["jsonrpc": "2.0", "method": "notifications/message", "params": ["n": index, "pad": padding]], to: app)
            }
        }.start()

        var actual = 0
        while output.next(where: { $0["method"] as? String == "notifications/message" }) != nil {
            actual += 1
            if actual == lines { break }
        }

        XCTAssertEqual(actual, lines)
        close(clientIn.write)
    }

    func testTheBridgeOutlivesAnAppRestart() throws {
        let path = "/tmp/sn-mcp-\(UUID().uuidString.prefix(8)).sock"
        let first = MCPServer(socketPath: path, context: MCPSessionTests.FakeContext())
        try first.start()
        let clientIn = Pipe()
        let clientOut = Pipe()
        let bridge = Thread {
            _ = MCPBridge.run(socketPath: path, input: clientIn.read, output: clientOut.write,
                              hello: ["type": "hello", "claudeSessionId": "s-1", "parentPid": 1])
            // The client closed: its output closes too, so the reader ends.
            close(clientIn.read)
            close(clientOut.write)
        }
        bridge.start()
        defer { close(clientIn.write) }
        let output = Output(fd: clientOut.read)

        send(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]],
             to: clientIn.write)
        XCTAssertNotNil(output.next { MCPProtocol.sameID($0["id"], 1) })
        send(["jsonrpc": "2.0", "method": "notifications/initialized"], to: clientIn.write)

        first.stop()
        let second = MCPServer(socketPath: path, context: MCPSessionTests.FakeContext())
        try second.start()
        defer { second.stop() }

        let changed = output.next { $0["method"] as? String == "notifications/tools/list_changed" }
        XCTAssertNotNil(changed)
        send(["jsonrpc": "2.0", "id": 2, "method": "tools/list"], to: clientIn.write)
        let actual = output.next { MCPProtocol.sameID($0["id"], 2) }

        let tools = (actual?["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        XCTAssertFalse(tools?.isEmpty ?? true)
        XCTAssertEqual(second.sessions.first?.caller.claudeSessionID, "s-1")
    }
}
