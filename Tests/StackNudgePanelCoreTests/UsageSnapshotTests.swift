import XCTest

@testable import StackNudgePanelCore

// The quota windows `event:usage` sends, and the changes a listener is sent.
final class UsageSnapshotTests: XCTestCase {

    private let reset = Date(timeIntervalSince1970: 1_800_000_000.6)

    private func tier(_ used: Double, resets: Date? = nil) -> QuotaTier {
        QuotaTier(utilization: used, resetsAt: resets)
    }

    private func claude(five: QuotaTier? = nil, week: QuotaTier? = nil) -> QuotaSnapshot {
        QuotaSnapshot(fiveHour: five, sevenDay: week, sevenDayOpus: nil, sevenDaySonnet: nil, planType: "max")
    }

    private func list(claude: QuotaSnapshot? = nil, codex: CodexQuotaSnapshot? = nil,
                      threshold: Int = 80) -> [UsageSnapshot] {
        UsageSnapshot.list(claude: claude, codex: codex, antigravity: nil, pi: nil, threshold: threshold)
    }

    func testClaudeFiveHourAndWeek() {
        let usage = list(claude: claude(five: tier(41, resets: reset), week: tier(62.6)))
        XCTAssertEqual(usage.map(\.id), ["claude.short", "claude.long"])
        XCTAssertEqual(usage.map(\.label), ["5h", "7d"])
        XCTAssertEqual(usage.map(\.used), [41, 63])
        XCTAssertEqual(usage[0].resetsAt, Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertNil(usage[1].resetsAt)
    }

    func testUltraWeekOnlyIsShort() {
        let usage = list(claude: claude(week: tier(30)))
        XCTAssertEqual(usage.map(\.id), ["claude.short"])
        XCTAssertEqual(usage[0].label, "7d")
    }

    func testHotAtThreshold() {
        XCTAssertTrue(list(claude: claude(five: tier(80)), threshold: 80)[0].hot)
        XCTAssertFalse(list(claude: claude(five: tier(79.4)), threshold: 80)[0].hot)
    }

    func testClientWithoutDataLeftOut() {
        let codex = CodexQuotaSnapshot(primary: tier(10), secondary: nil, planType: "plus")
        let usage = list(claude: nil, codex: codex)
        XCTAssertEqual(usage.map(\.id), ["codex.short"])
        XCTAssertEqual(usage[0].client, "codex")
    }

    func testGoneWindowReported() {
        let old = list(claude: claude(five: tier(41), week: tier(63)))
        let new = list(claude: claude(five: tier(41)))
        let changes = UsageSnapshot.changes(from: old, to: new)
        XCTAssertEqual(changes.map(\.id), ["claude.long"])
        XCTAssertEqual(changes[0].fields["state"], .string("gone"))
        XCTAssertNil(old[0].fields["state"])
        XCTAssertNil(old[0].fields["resets_at"])
    }

    func testChangedWindowSentOnce() {
        let old = list(claude: claude(five: tier(41)))
        XCTAssertTrue(UsageSnapshot.changes(from: old, to: old).isEmpty)
        let changes = UsageSnapshot.changes(from: old, to: list(claude: claude(five: tier(45, resets: reset))))
        XCTAssertEqual(changes[0].fields["used"], .int(45))
        XCTAssertEqual(changes[0].fields["resets_at"], .int(1_800_000_000))
    }
}
