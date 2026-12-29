import Foundation

// One permission prompt as stack-nudge describes it to a service extension
// behind `event:nudge`. Never the FIFO path, pids or transcript path: the id
// is what a caller names the prompt by.
struct PromptSnapshot: Equatable {
    let id: String
    // Handle of the session it came from, as `event:session` names it.
    let session: String?
    let agent: String
    let title: String
    let detail: String
    let since: Date
    // The hook is still waiting, so an answer can reach it.
    let answerable: Bool
    let resolved: Bool

    static func list(events: [NudgeEvent], sessions: [Session],
                     isBlocking: (NudgeEvent) -> Bool = { $0.isStillBlocking }) -> [PromptSnapshot] {
        events.filter { !$0.isFeed && $0.kind == .permission }.map { event in
            let owner = sessions.first { event.agentPID == $0.pid }
                ?? sessions.first { event.claudeSessionID != nil && event.claudeSessionID == $0.claudeSessionID }
            return PromptSnapshot(
                id: event.id.uuidString,
                session: owner.map { "\($0.agent)-\($0.pid)" },
                agent: event.agent, title: event.title, detail: event.message,
                since: Date(timeIntervalSince1970: event.timestamp.timeIntervalSince1970.rounded(.down)),
                answerable: isBlocking(event), resolved: false)
        }
    }

    // Each prompt that's new or changed, then each gone one marked resolved.
    static func changes(from old: [PromptSnapshot], to new: [PromptSnapshot]) -> [PromptSnapshot] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Set(new.map(\.id))
        let changed = new.filter { before[$0.id] != $0 }
        let gone = old.filter { !now.contains($0.id) && !$0.resolved }.map { $0.resolving() }
        return changed + gone
    }

    private func resolving() -> PromptSnapshot {
        PromptSnapshot(id: id, session: session, agent: agent, title: title, detail: detail,
                       since: since, answerable: false, resolved: true)
    }

    var fields: [String: ServiceProtocol.Value] {
        var fields: [String: ServiceProtocol.Value] = [
            "prompt": .string(id), "agent": .string(agent), "title": .string(title),
            "detail": .string(detail), "since": .int(Int(since.timeIntervalSince1970)),
            "answerable": .bool(answerable), "state": .string(resolved ? "resolved" : "waiting"),
        ]
        if let session { fields["session"] = .string(session) }
        return fields
    }
}
