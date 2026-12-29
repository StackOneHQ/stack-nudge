import Foundation

// One of your open PRs as stack-nudge describes it to a service extension
// behind `event:github`, in search order.
struct GitHubSnapshot: Equatable {
    let url: String
    let repo: String
    let number: Int
    let title: String
    let draft: Bool
    let review: String?
    let mergeable: String?
    let ci: String?
    // Unresolved review threads among the last 30 fetched.
    let threads: Int
    // All 30 fetched are unresolved, so there may be more.
    let threadsMore: Bool
    var gone = false

    var id: String { url }

    private static let threadWindow = 30

    static func list(_ snapshot: GitHubFeed.Snapshot) -> [GitHubSnapshot] {
        snapshot.mine.map { pr in
            let unresolved = pr.reviewThreads.nodes.filter { $0.isResolved != true }.count
            return GitHubSnapshot(
                url: pr.url, repo: pr.repository.nameWithOwner, number: pr.number, title: pr.title,
                draft: pr.isDraft, review: pr.reviewDecision, mergeable: pr.mergeable,
                ci: pr.commits.nodes.first?.commit.statusCheckRollup?.state,
                threads: unresolved, threadsMore: unresolved >= threadWindow)
        }
    }

    // Each PR that's new or changed, then each gone one marked gone.
    static func changes(from old: [GitHubSnapshot], to new: [GitHubSnapshot]) -> [GitHubSnapshot] {
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let now = Set(new.map(\.id))
        let changed = new.filter { before[$0.id] != $0 }
        let gone = old.filter { !now.contains($0.id) && !$0.gone }.map { snapshot -> GitHubSnapshot in
            var copy = snapshot
            copy.gone = true
            return copy
        }
        return changed + gone
    }

    var fields: [String: ServiceProtocol.Value] {
        var fields: [String: ServiceProtocol.Value] = [
            "id": .string(id), "repo": .string(repo), "number": .int(number), "title": .string(title),
            "url": .string(url), "draft": .bool(draft), "threads": .int(threads),
            "threads_more": .bool(threadsMore),
        ]
        if let review { fields["review"] = .string(review) }
        if let mergeable { fields["mergeable"] = .string(mergeable) }
        if let ci { fields["ci"] = .string(ci) }
        if gone { fields["state"] = .string("gone") }
        return fields
    }
}
