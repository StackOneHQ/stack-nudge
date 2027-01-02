import Foundation

// The lines waiting to be handed to the voice daemon, which takes them one at a
// time (see Speaker). A nudge is only worth hearing while it's current, so the
// backlog stays short: a line already waiting isn't queued twice, the oldest
// go once there are more than `maxLines`, and a line that has waited
// `maxAge` is dropped unspoken rather than heard long after the fact.
struct SpeechBacklog {

    struct Line: Equatable {
        let text: String
        let voice: String
        let speed: String
        // espeak's code for the text's language; nil leaves it to stackvox.
        let language: String?
        let normalize: Bool
        let queuedAt: Date
    }

    static let maxLines = 5
    static let maxAge: TimeInterval = 45

    private(set) var lines: [Line] = []

    mutating func add(_ line: Line) {
        guard !lines.contains(where: { $0.text == line.text }) else { return }
        lines.append(line)
        if lines.count > Self.maxLines {
            lines.removeFirst(lines.count - Self.maxLines)
        }
    }

    // The line to offer next, after dropping any that waited too long. It
    // stays in the backlog until `remove`, so a refused line is offered again.
    mutating func next(now: Date) -> Line? {
        lines.removeAll { now.timeIntervalSince($0.queuedAt) >= Self.maxAge }
        return lines.first
    }

    // Removes that line if it's still waiting. By identity rather than
    // position: the head can change while the line's client runs.
    mutating func remove(_ line: Line) {
        lines.removeAll { $0 == line }
    }

    mutating func clear() { lines.removeAll() }
}
