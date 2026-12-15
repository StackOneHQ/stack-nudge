import XCTest

@testable import StackNudgePanelCore

final class ClaudeCliQuotaProbeTests: XCTestCase {

    // MARK: - parseTierLine

    func testParseTierLineWithResetsSuffix() {
        let line = "Current session: 2% used · resets Jun 30 at 6:50pm (Europe/London)"
        // Pinned: parseResetsAt range-checks against plausibleWindow, so a fixed
        // date in the fixture stops parsing once the wall clock drifts more than
        // 60 days past it. Reading `Date()` here made this a time bomb that went
        // off ~2 months after it was written.
        let june = Date(timeIntervalSince1970: 1_782_000_000)  // 2026-06-21
        let parsed = ClaudeCliQuotaProbe.parseTierLine(line, now: june)
        XCTAssertEqual(parsed?.name, "session")
        XCTAssertEqual(parsed?.tier.utilization, 2)
        XCTAssertNotNil(parsed?.tier.resetsAt)
    }

    func testParseTierLineWithoutResetsSuffix() {
        // 0% lines omit the "· resets" suffix.
        let line = "Current week (Sonnet only): 0% used"
        let parsed = ClaudeCliQuotaProbe.parseTierLine(line)
        XCTAssertEqual(parsed?.name, "week (Sonnet only)")
        XCTAssertEqual(parsed?.tier.utilization, 0)
        XCTAssertNil(parsed?.tier.resetsAt)
    }

    func testParseTierLineRejectsMalformed() {
        XCTAssertNil(ClaudeCliQuotaProbe.parseTierLine("not a tier line"))
        XCTAssertNil(ClaudeCliQuotaProbe.parseTierLine("Current session: pct used"))
        XCTAssertNil(ClaudeCliQuotaProbe.parseTierLine("Current: 5% used"))
    }

    // MARK: - parseResultText

    func testParseResultTextFullOutput() {
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 2% used · resets Jun 30 at 6:50pm (Europe/London)
        Current week (all models): 23% used · resets Jul 4 at 3am (Europe/London)
        Current week (Sonnet only): 0% used
        Current week (Opus only): 12% used · resets Jul 4 at 3am (Europe/London)

        What's contributing to your limits usage?
        Approximate, based on local sessions on this machine — does not include other devices or claude.ai.

        Last 24h · 1346 requests · 12 sessions
          93% of your usage was at >150k context
        """
        switch ClaudeCliQuotaProbe.parseResultText(text) {
        case .ok(let snap):
            XCTAssertEqual(snap.fiveHour?.utilization, 2)
            XCTAssertEqual(snap.sevenDay?.utilization, 23)
            XCTAssertEqual(snap.sevenDaySonnet?.utilization, 0)
            XCTAssertEqual(snap.sevenDayOpus?.utilization, 12)
            XCTAssertNil(snap.planType, "planType is filled in by fetch(), not parseResultText")
        default:
            XCTFail("Expected .ok")
        }
    }

    func testParseResultTextSoftFailWhenBucketsAbsent() {
        // Rate-limited / cold-cache shape — the "What's contributing" section
        // still renders but the server-fetched Current lines are missing. Some
        // accounts get it on every run (seen on a Team plan).
        let text = """
        You are currently using your subscription to power your Claude Code usage

        What's contributing to your limits usage?
        Approximate, based on local sessions on this machine.

        Last 24h · 1346 requests · 12 sessions
          93% of your usage was at >150k context
        """
        switch ClaudeCliQuotaProbe.parseResultText(text) {
        case .softFail: break
        default: XCTFail("Expected .softFail")
        }
    }

    func testParseResultTextSkipsMalformedLines() {
        // Only the well-formed Sonnet line should land in the snapshot.
        let text = """
        Current session: not a number used
        Current week (Sonnet only): 7% used
        Current: orphaned
        """
        switch ClaudeCliQuotaProbe.parseResultText(text) {
        case .ok(let snap):
            XCTAssertEqual(snap.sevenDaySonnet?.utilization, 7)
            XCTAssertNil(snap.fiveHour)
            XCTAssertNil(snap.sevenDay)
            XCTAssertNil(snap.sevenDayOpus)
        default:
            XCTFail("Expected .ok")
        }
    }

    func testParseResultTextIgnoresUnknownBucketNames() {
        // A new bucket label Anthropic adds in a future release shouldn't crash
        // us — it just gets dropped. Known lines around it must still parse.
        let text = """
        Current month (experimental): 50% used · resets Aug 1 at 12am (UTC)
        Current session: 8% used · resets Jul 1 at 9am (UTC)
        """
        switch ClaudeCliQuotaProbe.parseResultText(text) {
        case .ok(let snap):
            XCTAssertEqual(snap.fiveHour?.utilization, 8)
            XCTAssertNil(snap.sevenDay)
        default:
            XCTFail("Expected .ok")
        }
    }

    // Claude Code 2.1.346 put a progress segment between "used" and "resets".
    // The old pattern missed both of these lines and matched only the Fable one,
    // a bucket we don't map, so the read came back .ok with nothing in it.
    func testParseResultTextProgressSegment() {
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 10% used · 21m of 5h · resets Dec 15 at 4:30pm (Europe/London)
        Current week (all models): 33% used · day 3 of 7 · resets Dec 20 at 12am (Europe/London)
        Current week (Fable): 0% used · resets Dec 20 at 12am (Europe/London)
        """
        let now = ISO8601DateFormatter().date(from: "2026-12-15T12:00:00Z")!
        guard case .ok(let snap) = ClaudeCliQuotaProbe.parseResultText(text) else {
            return XCTFail("Expected .ok")
        }
        XCTAssertEqual(snap.fiveHour?.utilization, 10)
        XCTAssertEqual(snap.sevenDay?.utilization, 33)
        XCTAssertEqual(snap.fiveHour?.windowLength, QuotaWindow.fiveHours)
        XCTAssertEqual(snap.sevenDay?.windowLength, QuotaWindow.sevenDays)

        let session = ClaudeCliQuotaProbe.parseTierLine(
            "Current session: 10% used · 21m of 5h · resets Dec 15 at 4:30pm (Europe/London)", now: now)
        XCTAssertEqual(session?.tier.resetsAt,
                       ISO8601DateFormatter().date(from: "2026-12-15T16:30:00Z"))
    }

    func testTierResetsFindsTheSegmentWherever() {
        XCTAssertEqual(ClaudeCliQuotaProbe.tierResets("resets Jul 4 at 3am (UTC)"), "Jul 4 at 3am (UTC)")
        XCTAssertEqual(ClaudeCliQuotaProbe.tierResets("day 3 of 7 · resets Dec 20 at 12am (UTC)"),
                       "Dec 20 at 12am (UTC)")
        XCTAssertEqual(ClaudeCliQuotaProbe.tierResets("resets Dec 20 at 12am (UTC) · on pace"),
                       "Dec 20 at 12am (UTC)")
        XCTAssertNil(ClaudeCliQuotaProbe.tierResets("21m of 5h"))
    }

    // A segment with no reset still leaves the percentage readable.
    func testParseTierLineProgressWithoutReset() {
        let parsed = ClaudeCliQuotaProbe.parseTierLine("Current week (all models): 0% used · day 3 of 7")
        XCTAssertEqual(parsed?.tier.utilization, 0)
        XCTAssertNil(parsed?.tier.resetsAt)
    }

    // Only buckets we don't map: no numbers, so a soft-fail, which lets fetch()
    // fall back to Claude Code's cache instead of reporting an empty snapshot.
    func testParseResultTextSoftFailWhenOnlyUnmappedBuckets() {
        let text = """
        Current week (Fable): 0% used · resets Dec 20 at 12am (Europe/London)
        Current month (experimental): 50% used · resets Aug 1 at 12am (UTC)
        """
        guard case .softFail = ClaudeCliQuotaProbe.parseResultText(text) else {
            return XCTFail("Expected .softFail")
        }
    }

    // MARK: - parseEnvelope

    func testParseEnvelopeUnwrapsResultField() {
        let raw = #"{"type":"result","result":"Current session: 5% used\n"}"#
        switch ClaudeCliQuotaProbe.parseEnvelope(raw) {
        case .ok(let snap):
            XCTAssertEqual(snap.fiveHour?.utilization, 5)
        default:
            XCTFail("Expected .ok")
        }
    }

    func testParseEnvelopeRejectsNonJson() {
        switch ClaudeCliQuotaProbe.parseEnvelope("not json") {
        case .hardFail: break
        default: XCTFail("Expected .hardFail")
        }
    }

    func testParseEnvelopeRejectsEmpty() {
        switch ClaudeCliQuotaProbe.parseEnvelope("") {
        case .hardFail: break
        default: XCTFail("Expected .hardFail")
        }
        switch ClaudeCliQuotaProbe.parseEnvelope(nil) {
        case .hardFail: break
        default: XCTFail("Expected .hardFail")
        }
    }

    func testParseEnvelopeRejectsMissingResultField() {
        let raw = #"{"type":"result","other":"fields"}"#
        switch ClaudeCliQuotaProbe.parseEnvelope(raw) {
        case .hardFail: break
        default: XCTFail("Expected .hardFail")
        }
    }

    // MARK: - parseResetsAt

    func testParseResetsAtWithTimezone() {
        // `now` pinned near the reset: these used to lean on the real clock, which
        // stopped being safe once the parser began rejecting distant results.
        let parsed = ClaudeCliQuotaProbe.parseResetsAt(
            "Jun 30 at 6:50pm (Europe/London)",
            now: Self.london(year: 2026, month: 6, day: 29, hour: 12))
        XCTAssertNotNil(parsed)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let comps = cal.dateComponents([.month, .day, .hour, .minute], from: parsed!)
        XCTAssertEqual(comps.month, 6)
        XCTAssertEqual(comps.day, 30)
        XCTAssertEqual(comps.hour, 18)
        XCTAssertEqual(comps.minute, 50)
    }

    func testParseResetsAtBareHour() {
        // "3am" — no minutes — uses the alternate format.
        let parsed = ClaudeCliQuotaProbe.parseResetsAt(
            "Jul 4 at 3am (Europe/London)",
            now: Self.london(year: 2026, month: 7, day: 2, hour: 12))
        XCTAssertNotNil(parsed)
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let comps = cal.dateComponents([.month, .day, .hour, .minute], from: parsed!)
        XCTAssertEqual(comps.month, 7)
        XCTAssertEqual(comps.day, 4)
        XCTAssertEqual(comps.hour, 3)
        XCTAssertEqual(comps.minute, 0)
    }

    func testParseResetsAtMalformed() {
        XCTAssertNil(ClaudeCliQuotaProbe.parseResetsAt("nonsense"))
        XCTAssertNil(ClaudeCliQuotaProbe.parseResetsAt(""))
    }

    // The CLI omits the year, so a January reset read on New Year's Eve used to
    // splice in the *current* year and land ~12 months in the past.
    func testParseResetsAtRollsIntoNextYearAcrossNewYear() {
        let now = Self.london(year: 2026, month: 12, day: 31, hour: 23)
        let parsed = ClaudeCliQuotaProbe.parseResetsAt("Jan 1 at 3am (Europe/London)", now: now)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(Self.londonCalendar.component(.year, from: parsed!), 2027)
        // And it must be ahead of now, not behind it.
        XCTAssertGreaterThan(parsed!, now)
    }

    // Mirror direction. Without this the `year - 1` candidate is unpinned:
    // deleting it leaves every other test green while a December reset reads a
    // year into the future.
    func testParseResetsAtRollsBackAYearJustAfterNewYear() {
        let now = Self.london(year: 2027, month: 1, day: 1, hour: 0)
        let parsed = ClaudeCliQuotaProbe.parseResetsAt("Dec 31 at 11pm (Europe/London)", now: now)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(Self.londonCalendar.component(.year, from: parsed!), 2026)
        XCTAssertLessThan(parsed!, now)
    }

    // A neighbour winning by ~365 days is future-dated, so the past-guard
    // downstream never catches it — the Usage tab would state "Resets in 12
    // months" as fact. Out-of-window results are dropped instead.
    func testParseResetsAtRejectsImplausiblyDistantResult() {
        // Every candidate is months out from this `now`.
        let now = Self.london(year: 2026, month: 1, day: 15, hour: 12)
        XCTAssertNil(ClaudeCliQuotaProbe.parseResetsAt("Jul 15 at 3am (Europe/London)", now: now))
    }

    // An elapsed reset inside the window still parses — hiding it is the display
    // layer's job, not the parser's.
    func testParseResetsAtKeepsRecentlyElapsedReset() {
        let now = Self.london(year: 2026, month: 6, day: 10, hour: 12)
        let parsed = ClaudeCliQuotaProbe.parseResetsAt("Jun 3 at 3am (Europe/London)", now: now)
        XCTAssertNotNil(parsed)
        XCTAssertLessThan(parsed!, now)
    }

    // The ordinary case must keep resolving to the year it's read in.
    func testParseResetsAtKeepsCurrentYearMidYear() {
        let now = Self.london(year: 2026, month: 6, day: 1, hour: 12)
        let parsed = ClaudeCliQuotaProbe.parseResetsAt("Jun 3 at 3am (Europe/London)", now: now)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(Self.londonCalendar.component(.year, from: parsed!), 2026)
        XCTAssertGreaterThan(parsed!, now)
    }

    private static let londonCalendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        return cal
    }()

    private static func london(year: Int, month: Int, day: Int, hour: Int) -> Date {
        var comps = DateComponents()
        comps.year = year; comps.month = month; comps.day = day; comps.hour = hour
        return londonCalendar.date(from: comps)!
    }

    // MARK: - Session cleanup

    func testExtractSessionId() {
        let raw = #"{"type":"result","session_id":"abc-123","result":"x"}"#
        XCTAssertEqual(ClaudeCliQuotaProbe.extractSessionId(raw), "abc-123")
    }

    func testExtractSessionIdMissing() {
        XCTAssertNil(ClaudeCliQuotaProbe.extractSessionId(#"{"type":"result"}"#))
        XCTAssertNil(ClaudeCliQuotaProbe.extractSessionId("garbage"))
        XCTAssertNil(ClaudeCliQuotaProbe.extractSessionId(nil))
    }

    func testProbeSessionsDirEncodesCwd() {
        // "/Users/hiskud/.stack-nudge" → "-Users-hiskud--stack-nudge".
        // Claude replaces BOTH '/' and '.' with '-' (double dash for the
        // dot-prefix). The probe directory must match that encoding exactly,
        // or the cleanup-by-path will silently miss.
        let dir = ClaudeCliQuotaProbe.probeSessionsDir()
        let encoded = ClaudeCliQuotaProbe.probeCwd
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ".", with: "-")
        XCTAssertTrue(dir.hasSuffix("/.claude/projects/\(encoded)"))
        XCTAssertTrue(encoded.contains("--"),
                      "encoding must double-dash the dot-prefix on ~/.stack-nudge")
    }

    func testRemoveSessionFileRejectsPathTraversal() {
        // Defence in depth — a bogus session_id with slashes / .. must NOT
        // resolve to anything outside probeSessionsDir. Easiest assertion is
        // that the canary file we plant survives the call.
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("stack-nudge-canary-\(UUID().uuidString)")
        try? "canary".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        ClaudeCliQuotaProbe.removeSessionFile("../../../../../../\(tmp.lastPathComponent)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.path),
                      "removeSessionFile must reject anything outside its directory")
    }

    // MARK: - windowLength

    // The `/usage` text carries no window length, so it's inferred from the tier
    // name. Driven end-to-end through parseResultText rather than calling
    // windowLength(forTier:) directly, so the mapping is pinned as the snapshot
    // actually receives it: assigning the weekly tiers a 5-hour window pins their
    // pace markers to the far left forever, and left the whole suite green.
    func testWindowLengthsComeThroughTheRealParser() {
        let text = """
        Current session: 2% used · resets Jun 30 at 6:50pm (Europe/London)
        Current week (all models): 23% used · resets Jul 4 at 3am (Europe/London)
        Current week (Sonnet only): 0% used
        Current week (Opus only): 12% used · resets Jul 4 at 3am (Europe/London)
        """
        guard case .ok(let snap) = ClaudeCliQuotaProbe.parseResultText(text) else {
            return XCTFail("expected a parsed snapshot")
        }
        XCTAssertEqual(snap.fiveHour?.windowLength, QuotaWindow.fiveHours)
        XCTAssertEqual(snap.sevenDay?.windowLength, QuotaWindow.sevenDays)
        XCTAssertEqual(snap.sevenDayOpus?.windowLength, QuotaWindow.sevenDays)
        XCTAssertEqual(snap.sevenDaySonnet?.windowLength, QuotaWindow.sevenDays)
    }

    func testWindowLengthIsNilForAnUnknownTierName() {
        XCTAssertNil(ClaudeCliQuotaProbe.windowLength(forTier: "extra_usage"))
    }

    // MARK: - usageArgs

    func testUsageArgsIncludesStrictFlagWhenSupported() {
        XCTAssertEqual(
            ClaudeCliQuotaProbe.usageArgs(strictMcpConfig: true),
            ["--print", "--strict-mcp-config", "--output-format", "json", "/usage"])
    }

    func testUsageArgsOmitsStrictFlagWhenUnsupported() {
        XCTAssertEqual(
            ClaudeCliQuotaProbe.usageArgs(strictMcpConfig: false),
            ["--print", "--output-format", "json", "/usage"])
    }

    // MARK: - runUsage (--strict-mcp-config compatibility)

    private static let envelope = #"{"result":"Current session: 5% used\n"}"#

    func testRunUsageSendsTheFlagAndDoesNotRetryOnANewCli() {
        var calls: [[String]] = []
        let (raw, rejected) = ClaudeCliQuotaProbe.runUsage(strictMcpConfig: true) {
            calls.append($0); return Self.envelope
        }
        XCTAssertEqual(raw, Self.envelope)
        XCTAssertFalse(rejected)
        XCTAssertEqual(calls.count, 1, "a working flag must not trigger a retry")
        XCTAssertTrue(calls[0].contains("--strict-mcp-config"))
    }

    func testRunUsageRetriesWithoutTheFlagWhenAnOldCliRejectsIt() {
        // Old CLI: unknown flag → exit 1, empty stdout. Dropping it works.
        var calls: [[String]] = []
        let (raw, rejected) = ClaudeCliQuotaProbe.runUsage(strictMcpConfig: true) { args in
            calls.append(args)
            return args.contains("--strict-mcp-config") ? "" : Self.envelope
        }
        XCTAssertEqual(raw, Self.envelope, "the no-flag retry's output is what's used")
        XCTAssertTrue(rejected, "so the caller latches the flag off")
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls[0].contains("--strict-mcp-config"))
        XCTAssertFalse(calls[1].contains("--strict-mcp-config"))
    }

    func testRunUsageDoesNotLatchWhenTheRetryAlsoFails() {
        // Empty with the flag, empty again without it → a real outage, not the
        // flag. Don't latch, so the next poll still tries for the speedup.
        var calls = 0
        let (raw, rejected) = ClaudeCliQuotaProbe.runUsage(strictMcpConfig: true) { _ in
            calls += 1; return ""
        }
        XCTAssertEqual(raw, "")
        XCTAssertFalse(rejected)
        XCTAssertEqual(calls, 2)
    }

    func testRunUsageDoesNotRetryOnTimeout() {
        // nil is a timeout, not a flag rejection. Retrying would reload every MCP
        // server — the slow path this whole fix protects — so it must not happen.
        var calls = 0
        let (raw, rejected) = ClaudeCliQuotaProbe.runUsage(strictMcpConfig: true) { _ in
            calls += 1; return nil
        }
        XCTAssertNil(raw)
        XCTAssertFalse(rejected)
        XCTAssertEqual(calls, 1, "a timeout must not trigger a second, slower call")
    }

    func testRunUsageSkipsTheFlagOnceLatchedOff() {
        // strictMcpConfig:false is the latched state — send base args and don't
        // probe for a rejection again.
        var calls: [[String]] = []
        let (raw, rejected) = ClaudeCliQuotaProbe.runUsage(strictMcpConfig: false) {
            calls.append($0); return Self.envelope
        }
        XCTAssertEqual(raw, Self.envelope)
        XCTAssertFalse(rejected)
        XCTAssertEqual(calls.count, 1)
        XCTAssertFalse(calls[0].contains("--strict-mcp-config"))
    }

    // MARK: - softFailBackoff

    // The bug this guards: a rate-limited /usage was asked again every 60s, the
    // same as an ordinary poll, so the account never got out of its limit.
    func testSoftFailBackoffDoublesFromAMinute() {
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 1), 60)
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 2), 120)
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 3), 240)
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 4), 480)
    }

    func testSoftFailBackoffStopsAtFifteenMinutes() {
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 5), 900)
        XCTAssertEqual(ClaudeCliQuotaProbe.softFailBackoff(after: 40), 900)
    }
}
