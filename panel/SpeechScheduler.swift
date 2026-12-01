import Foundation

// What Speaker does with the backlog, without the processes: which line to hand
// the daemon next, and what a `stackvox say` exit means for it. Speaker keeps
// one of these on its speech queue and runs the clients it asks for.
struct SpeechScheduler {

    enum Settlement: Equatable {
        case next(cancelDaemon: Bool)   // offer the next line now
        case retry(cancelDaemon: Bool)  // offer the head again after busyRetryDelay
    }

    private(set) var backlog = SpeechBacklog()
    // The line a client is running for. Removed by identity when it settles,
    // since the backlog's head can change while it runs (a cancel, or more
    // lines than maxLines arriving).
    private(set) var inFlight: SpeechBacklog.Line?
    // Set by cancel(): the daemon was told to drop everything, so whatever the
    // running client reports is moot.
    private var inFlightCancelled = false
    // When the line now refused first was refused. Keyed to that line, so a
    // refusal that ended unresolved (the line expired, a cancel, Mute) can't
    // carry its age into a later burst and read as a wedged daemon.
    private var busy: (line: SpeechBacklog.Line, since: Date)?

    mutating func add(_ line: SpeechBacklog.Line) {
        backlog.add(line)
    }

    // The line to start a client for, or nil when one is already running or
    // nothing is waiting.
    mutating func nextOffer(now: Date) -> SpeechBacklog.Line? {
        guard inFlight == nil else { return nil }
        guard let line = backlog.next(now: now) else {
            busy = nil
            return nil
        }
        inFlight = line
        inFlightCancelled = false
        return line
    }

    // The client for the offered line couldn't be started: drop the line
    // rather than offering it forever.
    mutating func launchFailed() {
        if let line = inFlight { backlog.remove(line) }
        inFlight = nil
        busy = nil
    }

    mutating func settle(_ outcome: Speaker.SayOutcome, now: Date) -> Settlement {
        guard let line = inFlight else { return .next(cancelDaemon: false) }
        inFlight = nil
        if inFlightCancelled {
            busy = nil
            // The daemon took this line after the cancel reached it, so it
            // would play over whatever was asked for next. Cancel it too.
            return .next(cancelDaemon: outcome == .accepted)
        }
        switch outcome {
        case .accepted, .failed:
            backlog.remove(line)
            busy = nil
            return .next(cancelDaemon: false)
        case .busy:
            let since = busy.flatMap { $0.line == line ? $0.since : nil } ?? now
            if Speaker.looksWedged(busySince: since, now: now) {
                busy = nil
                return .retry(cancelDaemon: true)
            }
            busy = (line, since)
            return .retry(cancelDaemon: false)
        }
    }

    // Speak-selection's interrupt, and Mute or Quit: drop everything waiting,
    // and let the running client's exit neither remove nor re-offer anything.
    mutating func cancel() {
        backlog.clear()
        if inFlight != nil { inFlightCancelled = true }
        busy = nil
    }
}
