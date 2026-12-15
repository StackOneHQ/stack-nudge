import Foundation

// What a bridge remembers about its client so the app can restart under it.
// The app keeps each client's session on the connection, so a new app process
// starts with none: no handshake, no subscriptions. The bridge replays those
// to it, answers the requests the old process took with it, and tells the
// client its tools may have changed.
//
// Not thread-safe: the bridge holds its lock around every call.
struct MCPBridgeState {

    enum FromClient {
        // Send the line on to the app.
        case forward(Data)
        // Send this back to the client instead: the app isn't there.
        case answer(Data)
        // Nothing to send.
        case drop
    }

    static let droppedRequest = "stack-nudge closed before answering, so this may or may not have run. "
        + "Its tools come back once it's running again."

    // Requests the bridge makes itself when it replays, so their answers stay
    // with the bridge. A string id never collides with the numbers clients use,
    // and the prefix keeps it apart from a client that uses strings.
    static let replayIDPrefix = "stack-nudge-bridge-"

    private(set) var isConnected = false
    // The client's initialize, as sent: replayed with a bridge id.
    private var initialize: [String: Any]?
    private var initialized = false
    // resources/subscribe URIs, from a client on the older revision: ones
    // the app accepted, or ones taken while it was away.
    private var subscriptions: Set<String> = []
    // Subscribes the app hasn't answered yet, by request id: kept only if it
    // accepts them, so one it refused isn't replayed on every reconnect.
    private var pendingSubscribes: [(id: Any, uri: String)] = []
    // The app's requests still unanswered: on a drop, each is answered here.
    private var pending: [Any] = []
    private var replayIDs: Set<String> = []
    private var nextReplay = 0

    // MARK: - Client to app

    mutating func fromClient(_ line: Data) -> FromClient {
        guard let message = MCPProtocol.parse(line) else { return isConnected ? .forward(line) : .drop }
        let method = message["method"] as? String
        let id = MCPProtocol.requestID(of: message)
        let params = message["params"] as? [String: Any] ?? [:]
        if method == "initialize" { initialize = message }
        if method == "notifications/initialized" { initialized = true }
        if method == "notifications/cancelled" {
            pending.removeAll { MCPProtocol.sameID($0, params["requestId"]) }
        }
        let uri = params["uri"] as? String
        if method == "resources/unsubscribe", let uri {
            // Also one still waiting on the app, so its late answer can't
            // subscribe the client again.
            subscriptions.remove(uri)
            pendingSubscribes.removeAll { $0.uri == uri }
        }
        guard isConnected else {
            // A subscribe taken while the app is away is kept for it, so the
            // client that started before the app still hears its updates.
            if method == "resources/subscribe", let uri, let id {
                subscriptions.insert(uri)
                return MCPProtocol.encode(MCPProtocol.response(id: id, result: [:])).map(FromClient.answer) ?? .drop
            }
            if method == "resources/unsubscribe", let id {
                return MCPProtocol.encode(MCPProtocol.response(id: id, result: [:])).map(FromClient.answer) ?? .drop
            }
            guard let reply = MCPBridge.notRunningReply(to: message), let data = MCPProtocol.encode(reply)
            else { return .drop }
            return .answer(data)
        }
        if method == "resources/subscribe", let uri, let id { pendingSubscribes.append((id, uri)) }
        if let id, method != nil { pending.append(id) }
        return .forward(line)
    }

    // MARK: - App to client

    // The line to pass to the client, or nil for an answer to a replay.
    mutating func fromApp(_ line: Data) -> Data? {
        guard let message = MCPProtocol.parse(line), message["method"] == nil,
              let id = MCPProtocol.requestID(of: message)
        else { return line }
        if let replayID = id as? String, replayIDs.remove(replayID) != nil { return nil }
        pending.removeAll { MCPProtocol.sameID($0, id) }
        if let index = pendingSubscribes.firstIndex(where: { MCPProtocol.sameID($0.id, id) }) {
            if message["result"] != nil { subscriptions.insert(pendingSubscribes[index].uri) }
            pendingSubscribes.remove(at: index)
        }
        return line
    }

    // MARK: - The app's connection

    // A new connection: what goes to the app before anything from the client,
    // and what the client needs to hear. The hello comes first, as the app
    // expects of every connection. A client that hasn't shaken hands yet hears
    // nothing: it's about to, with the app itself.
    mutating func connected(hello: [String: Any]) -> (toApp: [Data], toClient: [Data]) {
        isConnected = true
        var toApp = [MCPProtocol.encode(hello)].compactMap { $0 }
        guard let initialize else { return (toApp, []) }
        var replayed = initialize
        replayed["id"] = replayID()
        toApp += [MCPProtocol.encode(replayed)].compactMap { $0 }
        if initialized {
            toApp += [MCPProtocol.encode(["jsonrpc": "2.0", "method": "notifications/initialized"])].compactMap { $0 }
        }
        for uri in subscriptions.sorted() {
            let subscribe: [String: Any] = ["jsonrpc": "2.0", "id": replayID(), "method": "resources/subscribe",
                                            "params": ["uri": uri]]
            toApp += [MCPProtocol.encode(subscribe)].compactMap { $0 }
        }
        let toClient = ["notifications/tools/list_changed", "notifications/resources/list_changed"]
            .compactMap { MCPProtocol.encode(MCPProtocol.notification($0, params: [:])) }
        return (toApp, toClient)
    }

    // The connection closed: an error for each request the app took with it.
    mutating func disconnected() -> [Data] {
        isConnected = false
        let dropped = pending
        pending.removeAll()
        pendingSubscribes.removeAll()
        replayIDs.removeAll()
        return dropped.compactMap {
            MCPProtocol.encode(MCPProtocol.error(id: $0, code: MCPProtocol.internalError, message: Self.droppedRequest))
        }
    }

    private mutating func replayID() -> String {
        nextReplay += 1
        let id = Self.replayIDPrefix + String(nextReplay)
        replayIDs.insert(id)
        return id
    }
}
