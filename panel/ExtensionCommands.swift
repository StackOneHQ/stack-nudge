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

    // The Events record of an answer an extension gave. Its tag puts it in a
    // bucket of its own, so the extension's other posts can't push it out.
    static func answerRecord(extensionID: String, name: String,
                             decision: ServiceProtocol.PromptDecision,
                             prompt: NudgeEvent, repo: String?) -> NudgeEvent {
        let verb = decision == .allow ? "allowed" : "denied"
        let place = repo.map { $0.isEmpty ? "" : " in \($0)" } ?? ""
        return .feed(source: .extension, tag: EventStore.answeredTag, severity: .info,
                     title: "\(name) \(verb) \(prompt.title)\(place)", message: repo ?? "",
                     name: name, extensionID: extensionID)
    }

    // Why the panel won't open for an extension right now, if it won't: never
    // over a field being edited, or a setup, update or uninstall screen.
    static func openPanelRefusal(mode: PanelMode, escapeCancels: Bool) -> String? {
        if escapeCancels { return "a field is being edited" }
        switch mode {
        case .bootstrap, .updateConfirm, .updating, .postUpdate, .uninstall:
            return "a setup, update or uninstall screen is showing"
        default:
            return nil
        }
    }

    // A session by the handle `event:session` gives it: "<agent>-<pid>".
    static func session(for handle: String, in sessions: [Session]) -> Session? {
        sessions.first { "\($0.agent)-\($0.pid)" == handle }
    }

    // Where an extension may open the panel: a tab, or one Settings category.
    // Anything else is refused.
    static func panelTarget(for tab: String) -> (mode: PanelMode, category: SettingsCategory?)? {
        switch tab {
        case "usage": return (.usage, nil)
        case "events": return (.events, nil)
        case "sessions": return (.sessions, nil)
        case "settings/integrations": return (.settings, .integrations)
        default: return nil
        }
    }
}
