import Darwin
import Foundation

// Herdr (a terminal workspace manager) runs agents under its own server, so the
// hook's process walk ends at the emulator around it, whose session id every
// Herdr pane shares. Raising that emulator leaves Herdr on whatever pane it last
// showed; the agent's environment names its pane, and Herdr's socket focuses it.
enum HerdrFocus {

    struct Target: Equatable {
        let pane: String    // HERDR_PANE_ID, e.g. "w5C:p1"
        let socket: String  // HERDR_SOCKET_PATH
    }

    static func parse(psOutput raw: String, pid: Int) -> Target? {
        guard let pane = EnvVarTerminalIntegration.parseEnvValues(raw, envVar: "HERDR_PANE_ID")[pid],
              let socket = EnvVarTerminalIntegration.parseEnvValues(raw, envVar: "HERDR_SOCKET_PATH")[pid]
        else { return nil }
        return Target(pane: pane, socket: socket)
    }

    // Reads the live env, as TmuxFocus does. Off the main thread.
    static func target(pid: Int) -> Target? {
        guard let raw = ProcessOutput.read(
            "/bin/ps", ["eww", "-o", "pid=,command=", "-p", String(pid)], timeout: 3)
        else { return nil }
        return parse(psOutput: raw, pid: pid)
    }

    // The pane's workspace and tab go first: pane.focus alone may not leave
    // the workspace on screen.
    static func requests(pane: String, workspace: String?, tab: String?) -> [(String, [String: String])] {
        var out: [(String, [String: String])] = []
        if let workspace { out.append(("workspace.focus", ["workspace_id": workspace])) }
        if let tab { out.append(("tab.focus", ["tab_id": tab])) }
        out.append(("pane.focus", ["pane_id": pane]))
        return out
    }

    // pane.get's reply: {"result":{"pane":{"workspace_id":…,"tab_id":…}}}.
    static func location(fromReply reply: Data) -> (workspace: String?, tab: String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: reply) as? [String: Any],
              let pane = (obj["result"] as? [String: Any])?["pane"] as? [String: Any]
        else { return (nil, nil) }
        return (pane["workspace_id"] as? String, pane["tab_id"] as? String)
    }

    static func focus(_ target: Target) {
        let place: (workspace: String?, tab: String?) =
            call(target.socket, method: "pane.get", params: ["pane_id": target.pane])
                .map(location(fromReply:)) ?? (nil, nil)
        for (method, params) in requests(pane: target.pane, workspace: place.workspace, tab: place.tab) {
            _ = call(target.socket, method: method, params: params)
        }
    }

    // One newline-delimited JSON request per connection; returns the reply line.
    private static func call(_ socketPath: String, method: String, params: [String: String]) -> Data? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: pathBytes)
            raw[pathBytes.count] = 0
        }
        let connected = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { return nil }
        let request: [String: Any] = ["id": "stack-nudge:\(method)", "method": method, "params": params]
        guard var line = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        line.append(0x0A)
        let sent = line.withUnsafeBytes { send(fd, $0.baseAddress, line.count, 0) }
        guard sent == line.count else { return nil }
        var reply = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while !reply.contains(0x0A) {
            let n = recv(fd, &buffer, buffer.count, 0)
            guard n > 0 else { break }
            reply.append(contentsOf: buffer[0..<n])
        }
        return reply.split(separator: 0x0A).first.map { Data($0) }
    }
}
