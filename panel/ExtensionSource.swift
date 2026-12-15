import Foundation

// Where extensions come from. The app's own catalogue is always the first
// source: StackOneHQ/stack-nudge-extensions-marketplace, which releases them
// separately from the app. Others are named in STACKNUDGE_EXTENSIONS_SOURCES,
// comma separated, each one of:
//
// - a GitHub repository, as owner/repo, publishing the same index and packages
//   on its own latest release, so a team can run a catalogue of its own, a
//   private one included, next to the public one;
// - a folder on this Mac, as a path starting with / or ~/, holding what a
//   release would publish: what scripts/package-extensions.sh package writes
//   in a catalogue's checkout. For trying an extension before it is raised as
//   a pull request, or for keeping a set of your own that is never published.
//
// What an extra source may grant is capped here, in the binary, and never by
// configuration. Its index carries the tiers that repo's reviewers gave each
// extension. A repository on the reviewed list keeps them, because its review
// is ours, and every other one is held to `view`. A setting could not be the
// ceiling: anything that can write ~/.stack-nudge/config could then add a
// repository that grants itself `trusted`.
//
// The list names repositories, not an owner. Being StackOneHQ's says nothing
// about who reviews a repository's releases: anyone who can publish a release
// on any of its repositories could attach an index granting `trusted`, and the
// config could name that repository. Adding a catalogue here is a reviewed
// change to the app. A folder is never on it: anything running as you can
// write one, so nothing vouches for what its index says.
struct ExtensionSource: Equatable, Hashable {

    enum Location: Equatable, Hashable {
        case repository(owner: String, repo: String)
        // Absolute, with ~ expanded and . and .. taken out, so two ways of
        // writing the same folder are one source.
        case folder(String)
    }

    let location: Location

    var owner: String? {
        if case .repository(let owner, _) = location { return owner }
        return nil
    }

    var repo: String? {
        if case .repository(_, let repo) = location { return repo }
        return nil
    }

    var folder: String? {
        if case .folder(let path) = location { return path }
        return nil
    }

    // How the setting, an entry and a record name it: owner/repo, or the
    // folder's absolute path.
    var slug: String {
        switch location {
        case .repository(let owner, let repo): return "\(owner)/\(repo)"
        case .folder(let path): return path
        }
    }

    // How a row names it: a folder under the home directory with ~, so the
    // part that tells two folders apart isn't the first thing truncated.
    var label: String {
        guard let folder else { return slug }
        return (folder as NSString).abbreviatingWithTildeInPath
    }

    static func label(_ slug: String) -> String {
        ExtensionSource(slug: slug)?.label ?? slug
    }

    // The extensions used to ship on the app's own release, and an app
    // release still carries a copy of this repository's for hosts older than
    // this one. What a host recorded as installed from the app's catalogue (no
    // source) is from here now, so nothing installed needs migrating.
    static let builtIn = ExtensionSource(owner: "StackOneHQ", repo: "stack-nudge-extensions-marketplace")
    static let configKey = "STACKNUDGE_EXTENSIONS_SOURCES"

    // The catalogues whose reviewers are ours, besides the app's own.
    static let reviewed = [ExtensionSource(owner: "StackOneHQ", repo: "stack-nudge-internal-marketplace")]

    // GitHub compares names without case, so these do too: StackOneHQ and
    // stackonehq are the same owner, and listing the app's own repository
    // again in lowercase must not make it a second source.
    var isBuiltIn: Bool { sameSource(as: .builtIn) }

    // A folder is the same folder only by its path.
    func sameSource(as other: ExtensionSource) -> Bool {
        switch (location, other.location) {
        case (.repository(let owner, let repo), .repository(let otherOwner, let otherRepo)):
            return owner.caseInsensitiveCompare(otherOwner) == .orderedSame
                && repo.caseInsensitiveCompare(otherRepo) == .orderedSame
        case (.folder(let path), .folder(let otherPath)):
            return path == otherPath
        default:
            return false
        }
    }

    // The most this source's index can give an extension.
    var ceiling: ExtensionTier {
        if isBuiltIn || Self.reviewed.contains(where: sameSource) { return .trusted }
        return .view
    }

    // Whether an owner/repo, as an entry or a record carries it (nil for the
    // app's own), names the same repository as another.
    static func same(_ slug: String?, _ other: String?) -> Bool {
        switch (slug, other) {
        case (nil, nil): return true
        case (let slug?, let other?):
            guard let source = ExtensionSource(slug: slug), let otherSource = ExtensionSource(slug: other)
            else { return false }
            return source.sameSource(as: otherSource)
        default: return false
        }
    }

    // owner/repo, as GitHub allows them, or a folder. Both halves of a
    // repository end up in an API path, so anything else is refused rather
    // than escaped.
    init?(slug: String) {
        let text = slug.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("/") || text == "~" || text.hasPrefix("~/") {
            guard let path = Self.folderPath(text) else { return nil }
            self.init(folder: path)
            return
        }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let owner = String(parts[0]), repo = String(parts[1])
        guard owner.range(of: "^[A-Za-z0-9](?:[A-Za-z0-9-]{0,38})$", options: .regularExpression) != nil,
              repo.range(of: "^[A-Za-z0-9._-]{1,100}$", options: .regularExpression) != nil,
              repo != ".", repo != ".."
        else { return nil }
        self.init(owner: owner, repo: repo)
    }

    init(owner: String, repo: String) {
        location = .repository(owner: owner, repo: repo)
    }

    init(folder: String) {
        location = .folder(folder)
    }

    // A folder as the setting may write it, made absolute. ~ is the home
    // directory and nobody else's (~someone/ isn't expanded, so it is
    // refused with every other path that doesn't start with /). A line break
    // or other control character is refused, since the setting is one line of
    // the config file, and so is a comma, which the setting splits entries on:
    // saved, it would come back as two entries.
    static func folderPath(_ text: String,
                           home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> String? {
        guard !text.contains(","),
              !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        let expanded = text == "~" ? home : text.hasPrefix("~/") ? home + text.dropFirst() : text
        guard expanded.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: expanded).standardized.path
    }

    // The extra sources the config names, in its order, without repeats and
    // without the app's own repository, which is always there already. An
    // entry that is neither owner/repo nor a folder is skipped and named, so
    // the browser can say which one it ignored.
    static func configured(_ config: [String: String]) -> (sources: [ExtensionSource], ignored: [String]) {
        guard let value = config[configKey] else { return ([], []) }
        var sources: [ExtensionSource] = []
        var ignored: [String] = []
        for item in value.split(separator: ",") {
            let text = item.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            guard let source = ExtensionSource(slug: text) else {
                ignored.append(text)
                continue
            }
            guard !source.isBuiltIn,
                  !sources.contains(where: { $0.sameSource(as: source) })
            else { continue }
            sources.append(source)
        }
        return (sources, ignored)
    }

    // MARK: - Editing the setting

    // Why the Other catalogues page didn't add what was typed, said under its
    // field rather than saved and left for the browser to complain about.
    enum EditProblem: Error, Equatable {
        case notOwnerRepo
        case builtIn
        case alreadyAdded

        var message: String {
            switch self {
            case .notOwnerRepo:
                return "That isn't a repository or a folder. Write a repository as owner/repo, like "
                    + "StackOneHQ/stack-nudge-internal-marketplace, and a folder as a path starting with / or ~/, "
                    + "with no comma in it."
            case .builtIn:      return "\(ExtensionSource.builtIn.slug) is always read. It doesn't need adding."
            case .alreadyAdded: return "That catalogue is already in the list."
            }
        }
    }

    // The setting's entries as written, in order. Kept as text rather than
    // parsed, so one that can't be read is still on the page to be removed
    // instead of vanishing from a list it is still in.
    static func entries(_ value: String?) -> [String] {
        (value ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // The setting with one more catalogue at the end. Refused rather than
    // written when it couldn't be read anyway: neither owner/repo nor a
    // folder, the app's own, or one already there (a repository under any
    // case, a folder however its path was written). A folder is written as
    // its absolute path.
    static func adding(_ text: String, to value: String?) -> Result<String, EditProblem> {
        guard let source = ExtensionSource(slug: text) else { return .failure(.notOwnerRepo) }
        guard !source.isBuiltIn else { return .failure(.builtIn) }
        let existing = entries(value)
        let taken = existing.contains { ExtensionSource(slug: $0)?.sameSource(as: source) ?? false }
        guard !taken else { return .failure(.alreadyAdded) }
        return .success((existing + [source.slug]).joined(separator: ","))
    }

    // The setting without an entry, and without anything else naming the same
    // catalogue, so a repeat written by hand goes with it. Nil once nothing
    // is left, which the page takes as removing the key.
    static func removing(_ entry: String, from value: String?) -> String? {
        let gone = ExtensionSource(slug: entry)
        let kept = entries(value).filter { item in
            if item == entry { return false }
            guard let gone, let source = ExtensionSource(slug: item) else { return true }
            return !source.sameSource(as: gone)
        }
        return kept.isEmpty ? nil : kept.joined(separator: ",")
    }
}
