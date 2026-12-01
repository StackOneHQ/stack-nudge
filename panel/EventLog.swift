import Foundation

// Durable, append-only record of nudges, so "what did the agents do overnight"
// survives a relaunch. EventStore's own list is a live triage queue — capped,
// pruned per session, and gone on quit; this is the history behind it.
//
// Deliberately a slim projection of NudgeEvent rather than the whole struct.
// Most of that struct is runtime plumbing — FIFO paths, PIDs, bundle IDs, IPC
// hooks — that is meaningless once the process it referred to has exited.
// Persisting only the descriptive fields means a replayed record cannot
// masquerade as actionable: it has no FIFO to answer and no PID to focus.
// Focus goes through `liveSession`, which finds the session still running.
struct EventRecord: Codable, Equatable, Identifiable {
    let at: Date
    let agent: String
    let kind: String
    let title: String
    let message: String
    let project: String?
    let session: String?
    // Feed events only, and optional so every line written before they
    // existed still parses (load drops a line that fails to decode).
    var source: String? = nil
    var tag: String? = nil
    var url: String? = nil
    // Identity and read state for feed events, so the unread list survives a
    // relaunch. All optional for the same reason as above. State changes are
    // appended as marker lines (below) rather than rewriting the file.
    var uid: String? = nil
    var severity: String? = nil
    var repo: String? = nil
    var pr: Int? = nil
    var key: String? = nil
    var read: Bool? = nil
    var removed: Bool? = nil
    // The service extension a feed event came from, for source "extension".
    var extensionID: String? = nil
    // A Stop that ended on a question (NudgeEvent.asksQuestion). Absent rather
    // than false otherwise, so a done turn's line is unchanged.
    var question: Bool? = nil

    static let markerKind = "state"

    // An append-only change to the event whose uid it carries. Folded into that
    // event's record at load and never shown as a record of its own.
    static func marker(uid: UUID, at: Date, read: Bool? = nil, removed: Bool? = nil) -> EventRecord {
        EventRecord(at: at, agent: "", kind: markerKind, title: "", message: "",
                    project: nil, session: nil, uid: uid.uuidString, read: read, removed: removed)
    }

    var isMarker: Bool { kind == Self.markerKind }

    // Stable within a load: the log is append-only and read in order, so the
    // index is enough for SwiftUI identity without persisting a UUID per line.
    var id: String { "\(at.timeIntervalSince1970)-\(agent)-\(message.hashValue)" }

    var projectName: String? {
        guard let project, !project.isEmpty else { return nil }
        return (project as NSString).lastPathComponent
    }

    // Free-text match across the fields a user would search by. Case-folded
    // rather than lowercased so a Turkish locale can't make "I" stop matching.
    func matches(_ needle: String) -> Bool {
        let q = needle.folding(options: [.caseInsensitive, .diacriticInsensitive],
                               locale: nil)
        guard !q.isEmpty else { return true }
        // "question" finds the turns that asked you something, whatever they asked.
        let kindWord = question == true ? "question" : ""
        for field in [message, title, agent, projectName ?? "", source ?? "", tag ?? "", kindWord] {
            if field.folding(options: [.caseInsensitive, .diacriticInsensitive],
                             locale: nil).contains(q) { return true }
        }
        return false
    }

    // The running session this record came from, found by its Claude session id
    // rather than anything stored about the pane: a pid or a tab id outlives
    // its process and can be reused, but a session id belongs to one session.
    // nil once that session has ended, and for agents whose hook sends no id.
    func liveSession(in sessions: [Session]) -> Session? {
        guard let session, !session.isEmpty else { return nil }
        return sessions.first { $0.status == .active && $0.claudeSessionID == session }
    }
}

// A history row with its id worked out once. `EventRecord.id` builds a string
// and hashes the whole message every time it's read, and a ForEach reads every
// row's id on every redraw, which over a full log is 10,000 of each per pass.
struct HistoryEntry: Identifiable, Equatable {
    let id: EventRecord.ID
    let record: EventRecord
}

// Reads and writes the JSONL log. File I/O is confined to `append` and `load`;
// the parsing and retention rules are static so they can be tested without
// touching disk.
final class EventLog {

    static let defaultPath = ("~/.stack-nudge/events.jsonl" as NSString).expandingTildeInPath

    // Records older than this are dropped at load. A month covers "what
    // happened while I was away" without letting the file grow forever.
    static let maxAge: TimeInterval = 30 * 24 * 60 * 60
    // Hard ceiling regardless of age, so a pathological week of hook spam
    // can't leave a file too big to parse at launch. Newest wins.
    static let maxRecords = 10_000

    private let path: String
    // Appends are serialised off the main thread: EventStore calls this from
    // the hook-delivery path, which must not block on disk.
    private let queue = DispatchQueue(label: "stack-nudge.event-log")

    init(path: String = EventLog.defaultPath) {
        self.path = path
    }

    func append(_ record: EventRecord) {
        queue.async { [path] in
            guard let line = Self.encode(record) else { return }
            let data = Data((line + "\n").utf8)
            let url = URL(fileURLWithPath: path)
            if let handle = try? FileHandle(forWritingTo: url) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
                return
            }
            // Only create when there is genuinely nothing there. createFile
            // unlinks and replaces, and it succeeds whenever the *directory* is
            // writable — so treating "couldn't open for writing" as "must not
            // exist" would discard the whole history the first time the file was
            // root-owned, restored read-only, or chmod'ed by a user who took the
            // README's note about prompt text seriously.
            guard !FileManager.default.fileExists(atPath: path) else { return }
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // 0600: the log carries prompt and tool text, so it should be no
            // more readable than the config beside it.
            FileManager.default.createFile(atPath: path, contents: data,
                                           attributes: [.posixPermissions: 0o600])
        }
    }

    // Newest first, already trimmed. Rewrites the file when trimming dropped
    // anything, so retention is enforced once per launch rather than on every
    // append (which would mean rewriting the whole file per nudge).
    func load(now: Date = Date()) -> [EventRecord] {
        // Through the queue: appends write on it, and an unsynchronised read
        // could catch a half-written line. parse() would skip the torn line
        // rather than fail, but silently losing a record is still a bug.
        let contents = queue.sync { try? String(contentsOfFile: path, encoding: .utf8) }
        guard let text = contents else { return [] }
        let all = Self.parse(text)
        let kept = Self.trim(all, now: now)
        if kept.count != all.count { rewrite(kept) }
        return Self.resolve(kept).reversed()
    }

    // Block until queued writes have landed. Appends are fire-and-forget on the
    // hook path, so tests (and anything that needs the file settled) need a way
    // to wait for them without sleeping.
    func flush() {
        queue.sync {}
    }

    func clear() {
        queue.async { [path] in
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    private func rewrite(_ records: [EventRecord]) {
        queue.async { [path] in
            let body = records.compactMap(Self.encode).joined(separator: "\n")
            try? (body + "\n").write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    // MARK: - Pure

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        // One record per line — a pretty-printed object would break the format.
        e.outputFormatting = []
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    static func encode(_ record: EventRecord) -> String? {
        guard let data = try? encoder.encode(record) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // Oldest first, matching file order. A line that doesn't parse is skipped
    // rather than aborting the load: a half-written final line from a crash or
    // a hand-edit must not cost the user their whole history.
    static func parse(_ text: String) -> [EventRecord] {
        text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(EventRecord.self, from: data)
        }
    }

    // Applies marker lines to the records they name, oldest first in and out.
    // A later marker wins; one naming a record that is gone is dropped.
    static func resolve(_ records: [EventRecord]) -> [EventRecord] {
        var read: [String: Bool] = [:]
        var removed: [String: Bool] = [:]
        for record in records where record.isMarker {
            guard let uid = record.uid else { continue }
            if let value = record.read { read[uid] = value }
            if let value = record.removed { removed[uid] = value }
        }
        return records.filter { !$0.isMarker }.map { record in
            guard let uid = record.uid else { return record }
            var folded = record
            folded.read = read[uid] ?? record.read
            folded.removed = removed[uid] ?? record.removed
            return folded
        }
    }

    // Age first, then the count ceiling — so a burst inside the window can't
    // push out older records that are still inside it until the cap actually
    // binds. Input and output are both oldest-first.
    static func trim(_ records: [EventRecord], now: Date = Date()) -> [EventRecord] {
        let cutoff = now.addingTimeInterval(-maxAge)
        let fresh = records.filter { $0.at >= cutoff }
        guard fresh.count > maxRecords else { return fresh }
        return Array(fresh.suffix(maxRecords))
    }
}
