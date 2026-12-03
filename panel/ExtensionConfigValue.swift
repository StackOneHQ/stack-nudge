import Foundation

// The rules for a value written to an extension's config key, wherever it is
// written from: a text row on the extension's page, a picker, or a value a
// service offered. Pure, so they are testable without a page.
enum ExtensionConfigValue {

    // Two things are refused, and neither is about trusting the user — the
    // config file is theirs and they can write anything into it by hand.
    //
    // A value naming a scheme must name https. An extension handed an http://
    // endpoint sends a request the user believes is encrypted, and nothing
    // downstream would ever say so; the Derby's own script refuses one too, but
    // the field is where a person can still be told about it.
    //
    // A line break is refused because the config file is line-based. ConfigFile
    // rewrites the single line that sets a key, so a pasted value carrying one
    // doesn't set a long value — it sets a short one and appends whatever
    // followed as its own directive. Checked on the raw value, before the trim
    // a save applies, so a leading or trailing one is named too.
    static func problem(with value: String) -> String? {
        if value.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) {
            return "Line breaks aren't allowed here."
        }
        // Everything else invisible, named for what it is. A tab pasted out of
        // a spreadsheet is a control character and not a line break, and being
        // told about line breaks you didn't type is worse than being told
        // nothing.
        if value.unicodeScalars.contains(where: {
            CharacterSet.controlCharacters.contains($0)
                || CharacterSet.newlines.contains($0)
                || CharacterSet.illegalCharacters.contains($0)
        }) {
            return "That contains a character that can't be stored here."
        }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("://") else { return nil }
        guard trimmed.lowercased().hasPrefix("https://") else {
            return "Only https:// addresses are allowed."
        }
        return nil
    }

    // A typed key may only be saved as one of its values. Empty clears it, as
    // for any key, and what's already saved stays acceptable even if a service
    // isn't offering it right now.
    static func problem(with value: String, for key: ExtensionManifest.ConfigKey,
                        offered: [ConfigOption], saved: String?) -> String? {
        if let problem = problem(with: value) { return problem }
        guard !value.isEmpty, !key.kind.isText, value != saved,
              !key.kind.accepts(value, offered: offered) else { return nil }
        let options = key.kind.options(offered: offered, saved: nil).map(\.value)
        if options.isEmpty { return "That isn't one of the values it offers right now." }
        return "Use one of: " + options.prefix(8).joined(separator: ", ")
            + (options.count > 8 ? ", …" : "") + "."
    }

    // An unset key is removed rather than written empty: the runtime treats a
    // declared-but-empty key as absent, so writing "" would leave a line in the
    // config file that means nothing and reads like a configured value.
    static func writeToConfigFile(_ key: String, _ value: String?) {
        if let value {
            // Refused here as well as on the page and in ConfigFile itself.
            guard !ConfigFile.containsLineBreak(value) else { return }
            ConfigFile.write(key: key, value: value)
        } else {
            ConfigFile.remove(key: key)
        }
    }

    // A multiple key's saved value is its selected option values joined with
    // this, so an option value can't contain it.
    static let separator = ","

    // The values in a stored multiple value, trimmed so a hand-edited
    // "Work, Team" reads as two. Empty parts are dropped; repeats are not
    // kept.
    static func split(_ stored: String?) -> [String] {
        var seen = Set<String>()
        return (stored ?? "").components(separatedBy: separator)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // The selection as stored: in the order of `order`, then any selected
    // value it doesn't list. Nil when nothing is selected, which unsets the
    // key.
    static func join(_ selected: Set<String>, order: [String]) -> String? {
        let ordered = order.filter(selected.contains)
        let extras = selected.subtracting(order).sorted()
        let all = ordered + extras
        return all.isEmpty ? nil : all.joined(separator: separator)
    }

    // What a multiple key's row shows: the first two labels, then how many
    // more. `unset` stands for nothing selected.
    static func summary(of labels: [String], unset: String) -> String {
        guard !labels.isEmpty else { return unset }
        let shown = labels.prefix(2).joined(separator: ", ")
        return labels.count > 2 ? "\(shown) +\(labels.count - 2)" : shown
    }
}

// A multiple key's checklist while it is open: what is on offer, what is
// ticked and which option Space would toggle. A value type so the keys that
// drive it are testable without a page.
struct ExtensionChecklist: Equatable {
    let id: String
    let key: String
    let options: [ConfigOption]
    var checked: Set<String>
    var highlighted = 0

    init(id: String, key: String, options: [ConfigOption], saved: [String]) {
        self.id = id
        self.key = key
        self.options = options
        self.checked = Set(saved)
    }

    // Wraps, as the row selection does.
    mutating func move(_ delta: Int) {
        guard !options.isEmpty else { return }
        highlighted = (highlighted + delta + options.count) % options.count
    }

    mutating func toggle() {
        guard options.indices.contains(highlighted) else { return }
        let value = options[highlighted].value
        if !checked.insert(value).inserted { checked.remove(value) }
    }

    var value: String? {
        ExtensionConfigValue.join(checked, order: options.map(\.value))
    }
}

extension ExtensionManifest.ConfigKey {

    // What a multiple key's checklist offers: the declared or offered values
    // in their order, then saved values that aren't on offer, so what's set is
    // always shown and can be unticked.
    func checklistOptions(offered: [ConfigOption], saved: [String]) -> [ConfigOption] {
        let listed = kind.options(offered: kind == .dynamic ? offered : [], saved: nil)
        let extras = saved.filter { value in !listed.contains { $0.value == value } }
        return listed + extras.map { ConfigOption(value: $0, label: $0) }
    }

    // Whether a selection may be saved: every value on offer or already saved.
    func acceptsSelection(_ values: [String], offered: [ConfigOption], saved: [String]) -> Bool {
        let allowed = Set(checklistOptions(offered: offered, saved: saved).map(\.value))
        return values.allSatisfy(allowed.contains)
    }
}
