import Foundation

// One quota window as stack-nudge describes it to a service extension behind
// `event:usage`: the default login of each client, short window then long.
struct UsageSnapshot: Equatable {
    // claude, codex, agy or pi.
    let client: String
    // short or long: the pill's inner and outer ring.
    let window: String
    let label: String
    // Percent used, 0…100.
    let used: Int
    let resetsAt: Date?
    // Used has reached the alert threshold.
    let hot: Bool
    var gone = false

    var id: String { "\(client).\(window)" }

    static func list(claude: QuotaSnapshot?, codex: CodexQuotaSnapshot?,
                     antigravity: AntigravityQuotaSnapshot?, pi: PiQuotaSnapshot?,
                     threshold: Int) -> [UsageSnapshot] {
        let clients: [(String, UsageClient)] = [
            ("claude", .claude), ("codex", .codex), ("agy", .antigravity), ("pi", .pi),
        ]
        return clients.flatMap { name, client -> [UsageSnapshot] in
            let quota = WidgetQuota.make(client: client, claude: claude, codex: codex,
                                         antigravity: antigravity, pi: pi)
            let windows = [("short", quota.short, quota.shortLabel), ("long", quota.long, quota.longLabel)]
            return windows.compactMap { window, tier, label in
                guard let tier else { return nil }
                let used = Int(max(0, min(100, tier.utilization)).rounded())
                return UsageSnapshot(
                    client: name, window: window, label: label, used: used,
                    resetsAt: tier.resetsAt.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) },
                    hot: used >= threshold)
            }
        }
    }

    // Each window that's new or changed, then each gone one marked gone.
    static func changes(from old: [UsageSnapshot], to new: [UsageSnapshot]) -> [UsageSnapshot] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Set(new.map(\.id))
        let changed = new.filter { before[$0.id] != $0 }
        let gone = old.filter { !now.contains($0.id) && !$0.gone }.map { snapshot -> UsageSnapshot in
            var copy = snapshot
            copy.gone = true
            return copy
        }
        return changed + gone
    }

    var fields: [String: ServiceProtocol.Value] {
        var fields: [String: ServiceProtocol.Value] = [
            "id": .string(id), "client": .string(client), "window": .string(window),
            "label": .string(label), "used": .int(used), "hot": .bool(hot),
        ]
        if let resetsAt { fields["resets_at"] = .int(Int(resetsAt.timeIntervalSince1970)) }
        if gone { fields["state"] = .string("gone") }
        return fields
    }
}
