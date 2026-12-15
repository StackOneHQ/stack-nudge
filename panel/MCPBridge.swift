import Darwin
import Foundation

// `stack-nudge --mcp`: what an MCP client launches. It speaks no MCP itself.
// It tells the running app who launched it, then relays JSON-RPC lines
// between the client's stdio and ~/.stack-nudge/mcp.sock, so the server lives
// in one place, the app (docs/design/local-mcp.md, "Transport").
//
// It lasts as long as its client does, not as long as the app: when the app
// quits or restarts, the bridge keeps answering the client and reconnects once
// the app is back (MCPBridgeState).
//
//     claude mcp add --scope user stack-nudge -- ~/Applications/StackNudge.app/Contents/MacOS/stack-nudge --mcp
enum MCPBridge {

    static let flag = "--mcp"

    static func runIfAsked() {
        guard CommandLine.arguments.contains(flag) else { return }
        exit(run(socketPath: MCPServer.defaultSocketPath))
    }

    // The first line on the socket: what the bridge can tell about its client
    // from its own process. The app trusts this rather than anything a model
    // says, because it comes from the process the client launched.
    static func hello(environment: [String: String] = ProcessInfo.processInfo.environment,
                      parentPID: Int32 = getppid()) -> [String: Any] {
        var hello: [String: Any] = ["type": "hello", "parentPid": Int(parentPID)]
        if let session = environment["CLAUDE_CODE_SESSION_ID"], !session.isEmpty {
            hello["claudeSessionId"] = session
        }
        if let path = executablePath(forPID: parentPID), let app = appName(fromExecutablePath: path) {
            hello["parentApp"] = app
            if let bundleID = bundleID(fromExecutablePath: path) { hello["parentBundleId"] = bundleID }
        }
        return hello
    }

    // "Claude" for /Applications/Claude.app/Contents/..., nil for a process
    // that isn't inside an app bundle (a CLI such as claude or codex).
    static func executablePath(forPID pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096)  // PROC_PIDPATHINFO_MAXSIZE
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    static func bundleID(fromExecutablePath path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return Bundle(path: String(path[..<range.lowerBound]) + ".app")?.bundleIdentifier
    }

    static func appName(fromExecutablePath path: String) -> String? {
        guard let range = path.range(of: ".app/") else { return nil }
        return (String(path[..<range.lowerBound]) as NSString).lastPathComponent
    }

    // How long to wait before trying the app's socket again, doubling up to
    // the cap: quick enough to catch a restart, slow enough to cost nothing
    // while the app is closed for the day.
    static let firstRetryDelay: TimeInterval = 0.25
    static let maxRetryDelay: TimeInterval = 5

    // Exit status: 0 when the client closes. Only the client going away ends
    // the bridge; the app going away starts the wait for it to come back.
    static func run(socketPath: String, input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO,
                    hello: [String: Any] = MCPBridge.hello()) -> Int32 {
        // A write to a socket the app just closed must fail, not kill the bridge.
        signal(SIGPIPE, SIG_IGN)
        let relay = Relay(socketPath: socketPath, output: output, hello: hello)
        // Tried once before reading the client, so a running app gets the
        // client's first line rather than the bridge answering it.
        relay.tryConnect()
        let appSide = Thread { relay.serveApp() }
        appSide.start()
        relay.serveClient(input: input)
        relay.closeApp()
        return 0
    }

    // One client's relay: the client's lines go to the app while it's
    // connected and are answered here while it isn't.
    private final class Relay {
        private let socketPath: String
        private let output: Int32
        private let hello: [String: Any]
        // Guards state, socket and connection. Never held across a write, so
        // reading the app's answers never waits on a write to the app.
        private let lock = NSLock()
        // Held for every write to the app and for closing its socket: a replay
        // finishes before the client's next line goes to the new connection,
        // and a socket isn't closed (and its number reused) under a write.
        private let appWriteLock = NSLock()
        private let outputLock = NSLock()
        private var state = MCPBridgeState()
        private var socket: Int32 = -1
        // Counts connections, so a line meant for one that has since closed
        // isn't written to the next.
        private var connection = 0
        private var clientGone = false

        init(socketPath: String, output: Int32, hello: [String: Any]) {
            self.socketPath = socketPath
            self.output = output
            self.hello = hello
        }

        @discardableResult
        func tryConnect() -> Bool {
            guard let fd = MCPBridge.connect(to: socketPath) else { return false }
            appWriteLock.lock()
            lock.lock()
            let lines = state.connected(hello: hello)
            socket = fd
            connection += 1
            lock.unlock()
            let replayed = lines.toApp.allSatisfy { MCPBridge.writeAll(fd, $0) }
            if !replayed {
                lock.lock()
                socket = -1
                let failed = state.disconnected()
                lock.unlock()
                Darwin.close(fd)
                appWriteLock.unlock()
                failed.forEach(toClient)
                return false
            }
            appWriteLock.unlock()
            lines.toClient.forEach(toClient)
            return true
        }

        func serveApp() {
            var delay = MCPBridge.firstRetryDelay
            while true {
                lock.lock()
                let fd = socket
                let done = clientGone
                lock.unlock()
                if done { return }
                guard fd >= 0 else {
                    if !tryConnect() { backOff(&delay) }
                    continue
                }
                var reader = MCPLineReader(fd: fd)
                var heardFromApp = false
                while var line = reader.next() {
                    heardFromApp = true
                    line.append(0x0A)
                    lock.lock()
                    let passed = state.fromApp(line)
                    lock.unlock()
                    if let passed { toClient(passed) }
                }
                lock.lock()
                socket = -1
                let failed = state.disconnected()
                lock.unlock()
                appWriteLock.lock()
                Darwin.close(fd)
                appWriteLock.unlock()
                failed.forEach(toClient)
                // A connection the app closed without a word backs off like a
                // refused one, so a socket that accepts and drops can't spin.
                if heardFromApp { delay = MCPBridge.firstRetryDelay } else { backOff(&delay) }
            }
        }

        private func backOff(_ delay: inout TimeInterval) {
            Thread.sleep(forTimeInterval: delay)
            delay = min(delay * 2, MCPBridge.maxRetryDelay)
        }

        func serveClient(input: Int32) {
            var reader = MCPLineReader(fd: input)
            while var line = reader.next() {
                line.append(0x0A)
                lock.lock()
                let action = state.fromClient(line)
                let target = (fd: socket, connection: connection)
                lock.unlock()
                switch action {
                case .forward(let data) where target.fd >= 0:
                    appWriteLock.lock()
                    lock.lock()
                    let stillOpen = socket == target.fd && connection == target.connection
                    lock.unlock()
                    // A failed write, or a connection gone since the decision,
                    // needs nothing here: the drop answers what's still open.
                    if stillOpen { MCPBridge.writeAll(target.fd, data) }
                    appWriteLock.unlock()
                case .answer(let reply):
                    toClient(reply)
                default:
                    break
                }
            }
        }

        func closeApp() {
            lock.lock()
            clientGone = true
            if socket >= 0 { Darwin.shutdown(socket, SHUT_RDWR) }
            lock.unlock()
        }

        private func toClient(_ data: Data) {
            outputLock.lock()
            MCPBridge.writeAll(output, data)
            outputLock.unlock()
        }
    }

    static func connect(to path: String) -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else { Darwin.close(fd); return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { dst in
            bytes.withUnsafeBytes { src in _ = memcpy(dst.baseAddress, src.baseAddress, bytes.count) }
        }
        let status = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else { Darwin.close(fd); return nil }
        return fd
    }

    @discardableResult
    static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let n = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if n <= 0 { return false }
                offset += n
            }
            return true
        }
    }

    // MARK: - The app isn't running

    static let notRunning = "stack-nudge isn't running, so none of its tools are available. Open StackNudge "
        + "and they come back without restarting this MCP server."

    // listChanged is declared so the client fetches the tools again when the
    // bridge tells it the app is back.
    private static let notRunningCapabilities: [String: Any] = ["tools": ["listChanged": true],
                                                                "resources": ["listChanged": true]]

    // The bridge's answer while the app is away: the client's startup
    // succeeds with no tools and a line saying why. It never launches the app.
    static func notRunningReply(to message: [String: Any]) -> [String: Any]? {
        guard let id = MCPProtocol.requestID(of: message), let method = message["method"] as? String else { return nil }
        let info: [String: Any] = ["name": "stack-nudge", "version": "not running"]
        switch method {
        case "initialize":
            let asked = (message["params"] as? [String: Any])?["protocolVersion"] as? String ?? ""
            let version = MCPProtocol.legacyVersions.contains(asked) ? asked : MCPProtocol.legacyVersions[0]
            return MCPProtocol.response(id: id, result: ["protocolVersion": version, "capabilities": notRunningCapabilities,
                                                         "serverInfo": info, "instructions": notRunning])
        case "server/discover":
            return MCPProtocol.response(id: id, result: ["resultType": "complete",
                                                         "supportedVersions": [MCPProtocol.currentVersion],
                                                         "capabilities": notRunningCapabilities,
                                                         "instructions": notRunning,
                                                         "_meta": [MCPProtocol.metaServerInfo: info]])
        case "ping":
            return MCPProtocol.response(id: id, result: [:])
        case "tools/list":
            return MCPProtocol.response(id: id, result: ["tools": [] as [Any], "resultType": "complete"])
        case "resources/list":
            return MCPProtocol.response(id: id, result: ["resources": [] as [Any], "resultType": "complete"])
        default:
            return MCPProtocol.error(id: id, code: MCPProtocol.methodNotFound, message: notRunning)
        }
    }
}
