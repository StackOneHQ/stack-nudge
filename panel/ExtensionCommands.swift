import Foundation

// What a service extension's focus and open-panel commands resolve to. Pure,
// so the rules are testable.
enum ExtensionCommands {
    enum Command { case focus, openPanel }

    // Both commands need "Let extensions control StackNudge" on.
    static func actionsRefusal(_ command: Command, actionsOn: Bool) -> String? {
        actionsOn ? nil : "extension actions are off"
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

    // A session by the handle `event:session` gives it: "<agent>-<pid>". Finished
    // sessions never match: their PID may have been reused.
    static func session(for handle: String, in sessions: [Session]) -> Session? {
        sessions.first { $0.status == .active && "\($0.agent)-\($0.pid)" == handle }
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
