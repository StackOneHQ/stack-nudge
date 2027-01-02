import XCTest

@testable import StackNudgePanelCore

// The open PRs `event:github` sends, and the changes a listener is sent.
final class GitHubSnapshotTests: XCTestCase {

    private func thread(_ id: Int, resolved: Bool) -> [String: Any] {
        ["id": "t\(id)", "isResolved": resolved,
         "comments": ["nodes": [["author": ["login": "alice", "__typename": "User"], "body": "Hmm", "url": "https://github.com/acme/app/pull/1#t\(id)"]]]]
    }

    private func pr(number: Int = 1, title: String = "Add the companion", ci: String? = "PENDING",
                    decision: Any = NSNull(), mergeable: Any = "MERGEABLE", draft: Bool = false,
                    threads: [[String: Any]] = []) -> [String: Any] {
        var commit: [String: Any] = ["oid": "a1"]
        commit["statusCheckRollup"] = ci.map { ["state": $0] } ?? NSNull()
        return [
            "number": number, "title": title, "url": "https://github.com/acme/app/pull/\(number)",
            "isDraft": draft, "reviewDecision": decision, "mergeable": mergeable,
            "repository": ["nameWithOwner": "acme/app"],
            "commits": ["nodes": [["commit": commit]]],
            "reviewThreads": ["nodes": threads], "comments": ["nodes": []], "reviews": ["nodes": []],
        ]
    }

    private func snapshot(mine: [[String: Any]], requested: [[String: Any]] = []) -> GitHubFeed.Snapshot {
        let root: [String: Any] = ["data": ["mine": ["nodes": mine], "requested": ["nodes": requested]]]
        let data = try! JSONSerialization.data(withJSONObject: root)
        return GitHubFeed.parse(String(data: data, encoding: .utf8)!)!
    }

    func testListTakesOnlyMine() {
        let requested: [String: Any] = [
            "number": 7, "title": "Fix", "url": "https://github.com/acme/api/pull/7",
            "author": ["login": "alice"], "repository": ["nameWithOwner": "acme/api"],
        ]
        let list = GitHubSnapshot.list(snapshot(mine: [pr(number: 2), pr(number: 1)], requested: [requested]))
        XCTAssertEqual(list.map(\.number), [2, 1])
        XCTAssertEqual(list[0].repo, "acme/app")
        XCTAssertEqual(list[0].id, "https://github.com/acme/app/pull/2")
    }

    func testCountsOnlyUnresolvedThreads() {
        let threads = [thread(1, resolved: false), thread(2, resolved: true), thread(3, resolved: false)]
        let list = GitHubSnapshot.list(snapshot(mine: [pr(threads: threads)]))
        XCTAssertEqual(list[0].threads, 2)
        XCTAssertFalse(list[0].threadsMore)
    }

    func testThirtyUnresolvedIsMore() {
        let threads = (1...30).map { thread($0, resolved: false) }
        let list = GitHubSnapshot.list(snapshot(mine: [pr(threads: threads)]))
        XCTAssertEqual(list[0].threads, 30)
        XCTAssertTrue(list[0].threadsMore)
    }

    func testCiFromLatestCommitRollup() {
        XCTAssertEqual(GitHubSnapshot.list(snapshot(mine: [pr(ci: "FAILURE")]))[0].ci, "FAILURE")
        XCTAssertNil(GitHubSnapshot.list(snapshot(mine: [pr(ci: nil)]))[0].ci)
    }

    func testChangesMarksRemovedGone() {
        let a = GitHubSnapshot.list(snapshot(mine: [pr(number: 1), pr(number: 2)]))
        let b = GitHubSnapshot.list(snapshot(mine: [pr(number: 1, ci: "SUCCESS")]))
        let changes = GitHubSnapshot.changes(from: a, to: b)
        XCTAssertEqual(changes.map(\.number), [1, 2])
        XCTAssertFalse(changes[0].gone)
        XCTAssertTrue(changes[1].gone)
        XCTAssertTrue(GitHubSnapshot.changes(from: b, to: b).isEmpty)
    }

    func testFieldsOmitAbsentOptionals() {
        let bare = GitHubSnapshot.list(snapshot(mine: [pr(ci: nil, mergeable: NSNull())]))[0].fields
        XCTAssertNil(bare["review"])
        XCTAssertNil(bare["mergeable"])
        XCTAssertNil(bare["ci"])
        XCTAssertNil(bare["state"])
        XCTAssertEqual(bare["threads"], .int(0))
        XCTAssertEqual(bare["threads_more"], .bool(false))
        XCTAssertEqual(bare["draft"], .bool(false))

        var full = GitHubSnapshot.list(snapshot(mine: [pr(ci: "SUCCESS", decision: "APPROVED")]))[0]
        full.gone = true
        let fields = full.fields
        XCTAssertEqual(fields["review"], .string("APPROVED"))
        XCTAssertEqual(fields["mergeable"], .string("MERGEABLE"))
        XCTAssertEqual(fields["ci"], .string("SUCCESS"))
        XCTAssertEqual(fields["state"], .string("gone"))
        XCTAssertEqual(fields["number"], .int(1))
        XCTAssertEqual(fields["repo"], .string("acme/app"))
    }

    func testAThreadWithNoResolvedFlagCountsAsUnresolved() {
        var bare = thread(1, resolved: false)
        bare.removeValue(forKey: "isResolved")
        let list = GitHubSnapshot.list(snapshot(mine: [pr(threads: [bare, thread(2, resolved: true)])]))
        XCTAssertEqual(list[0].threads, 1)
    }

    func testAGonePRIsNotEmittedAgain() {
        var gone = GitHubSnapshot.list(snapshot(mine: [pr(number: 2)]))[0]
        gone.gone = true
        XCTAssertTrue(GitHubSnapshot.changes(from: [gone], to: []).isEmpty)
    }
}
