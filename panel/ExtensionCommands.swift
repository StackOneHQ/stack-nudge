import Foundation

// What a trusted service extension's answer, focus and open-panel commands
// resolve to. Pure, so the rules that guard a permission answer are testable.
enum ExtensionCommands {
    enum AnswerOutcome: Equatable {
        case write(eventID: UUID, fifo: String)
        case refused(String)
    }

    // An answer reaches only the prompt it names, and only while that prompt is
    // a permission the hook is still blocking on. Never "the selected" one.
    static func answerOutcome(promptID: String, events: [NudgeEvent],
                              isBlocking: (NudgeEvent) -> Bool) -> AnswerOutcome {
        guard let id = UUID(uuidString: promptID),
              let event = events.first(where: { $0.id == id })
        else { return .refused("no prompt \(promptID)") }
        guard !event.isFeed, event.kind == .permission, let fifo = event.fifoPath
        else { return .refused("\(promptID) is not a permission prompt") }
        guard isBlocking(event) else { return .refused("\(promptID) is no longer waiting") }
        return .write(eventID: event.id, fifo: fifo)
    }

    // A session by the handle `event:session` gives it: "<agent>-<pid>".
    static func session(for handle: String, in sessions: [Session]) -> Session? {
        sessions.first { "\($0.agent)-\($0.pid)" == handle }
    }

    // The tabs an extension may open the panel on. Anything else is refused.
    static func panelMode(for tab: String) -> PanelMode? {
        switch tab {
        case "usage": return .usage
        case "events": return .events
        case "sessions": return .sessions
        default: return nil
        }
    }
}
