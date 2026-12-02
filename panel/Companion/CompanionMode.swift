import Foundation

// What the companion is reacting to, gathered from the same stores the pill's
// mascot reads. Kept as plain values so the mapping below is testable without
// a running app.
struct CompanionSignals: Equatable {
    // A pose forced from Settings or the Option menu; shows over everything.
    var preview: SkinMode?
    var muted = false
    var permissionWaiting = false
    var quotaStressed = false
    // An unread alert: CI failing, a merge conflict, a meeting about to start.
    var eventAlerting = false
    var eventWaiting = false
    var sessionBusy = false
    // Seconds since there was last anything to show; drives the nap.
    var quietFor: TimeInterval = 0
}

enum CompanionMode {
    // Five quiet minutes before the companion naps.
    static let sleepAfter: TimeInterval = 5 * 60

    // Highest priority first: a preview, then mute, which outranks the
    // activity it is hiding.
    // Alert is for trouble (quota past the threshold, an unread alert event);
    // a permission prompt is routine, so it waits like any other event
    // instead of alarming.
    static func mode(for s: CompanionSignals) -> SkinMode {
        if let preview = s.preview { return preview }
        if s.muted { return .muted }
        if s.quotaStressed || s.eventAlerting { return .alert }
        if s.permissionWaiting || s.eventWaiting { return .pending }
        if s.sessionBusy { return .thinking }
        // Live but idle sessions leave the character idle; they only keep it
        // from napping (CompanionController resets the quiet clock for them).
        return s.quietFor >= sleepAfter ? .sleeping : .idle
    }
}
