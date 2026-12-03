import XCTest

@testable import StackNudgePanelCore

// Pane state: what survives a refresh, what a failure does to a document that
// was already on screen, and which keypress runs which action.
@MainActor
final class ExtensionHostTests: XCTestCase {

    private func manifest(_ id: String, refresh: String = "{}", glance: Bool = false,
                          debug: String = "[]") -> ExtensionManifest {
        guard case .success(let m) = ExtensionManifest.parse(Data("""
            {"id":"\(id)","name":"\(id)","version":"1","schema":1,"refresh":\(refresh),"glance":\(glance),"debug":\(debug)}
            """.utf8)) else { fatalError("fixture manifest didn't parse") }
        return m
    }

    private func document(_ json: String) -> ExtensionDocument {
        guard case .success(let d) = ExtensionDocument.parse(Data(json.utf8)) else {
            fatalError("fixture document didn't parse")
        }
        return d
    }

    private var twoRows: ExtensionDocument {
        document("""
            {"schema":1,"rows":[
              {"id":"a","title":"A","actions":[{"id":"open","label":"Open","key":"return"}]},
              {"id":"b","title":"B"}],
             "actions":[{"id":"refresh","label":"Sync","key":"r"}]}
            """)
    }

    // A host wired to a runner that records what it was asked to run and hands
    // back whatever the test queued, so nothing spawns.
    private final class Recorder {
        var calls: [(id: String, action: String?, row: String?)] = []
    }

    private func host(_ manifests: [ExtensionManifest],
                      recorder: Recorder = Recorder(),
                      result: @escaping () -> ExtensionRuntime.Fetch = { .transient("stub") })
        -> (ExtensionHost, Recorder, [ExtensionTab]) {
        var published: [ExtensionTab] = []
        let host = ExtensionHost(onTabsChanged: { published = $0 },
                                 background: { $0() }, toMain: { $0() },
                                 runner: { manifest, action, row in
                                     recorder.calls.append((manifest.id, action, row))
                                     return result()
                                 })
        host.load(.init(installed: manifests))
        return (host, recorder, published)
    }

    // MARK: - Discovery

    func testLoadingPublishesATabPerManifest() {
        let (_, _, tabs) = host([manifest("derby"), manifest("radar")])
        XCTAssertEqual(tabs, [ExtensionTab(id: "derby", label: "derby"),
                              ExtensionTab(id: "radar", label: "radar")])
    }

    // Reinstalling an extension must not bring back the document from its
    // previous life — that one could be describing a completely different
    // version of the script.
    func testUninstallingDropsThePane() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        XCTAssertNotNil(host.pane("derby").document)
        host.load(.init())
        XCTAssertNil(host.pane("derby").document)
    }

    // MARK: - Fetch outcomes

    func testASuccessfulFetchReplacesTheDocumentAndClearsTheStatus() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        XCTAssertEqual(host.pane("derby").document, twoRows)
        XCTAssertEqual(host.pane("derby").status, .idle)
        XCTAssertNotNil(host.pane("derby").updatedAt)
        XCTAssertFalse(host.pane("derby").busy)
    }

    // The whole point of the transient/broken split: a blip must not blank a
    // pane that already had something worth looking at.
    func testATransientFailureKeepsTheLastGoodDocumentAndMarksItStale() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        host.finish("derby", .transient("exited 3"))
        XCTAssertEqual(host.pane("derby").document, twoRows)
        XCTAssertEqual(host.pane("derby").status, .stale("exited 3"))
    }

    // With nothing to show, "stale" would be a claim about an empty pane.
    func testATransientFailureOnAColdPaneIsBrokenNotStale() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .transient("timed out"))
        XCTAssertEqual(host.pane("derby").status, .broken("timed out"))
    }

    func testMalformedAndMissingAreAlwaysBroken() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        host.finish("derby", .malformed("not valid JSON"))
        XCTAssertEqual(host.pane("derby").status, .broken("not valid JSON"))
    }

    // MARK: - Selection

    func testArrowsWalkTheRowsAndStopAtTheEnds() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))

        host.moveSelection(on: "derby", by: 1)
        XCTAssertEqual(host.pane("derby").selectedRow, "a")
        host.moveSelection(on: "derby", by: 1)
        XCTAssertEqual(host.pane("derby").selectedRow, "b")
        host.moveSelection(on: "derby", by: 1)
        XCTAssertEqual(host.pane("derby").selectedRow, "b")
        host.moveSelection(on: "derby", by: -1)
        XCTAssertEqual(host.pane("derby").selectedRow, "a")
        host.moveSelection(on: "derby", by: -1)
        XCTAssertEqual(host.pane("derby").selectedRow, "a")
    }

    // Either arrow is a way in, so ↑ on a fresh pane doesn't look broken.
    func testUpFromNoSelectionTakesTheLastRow() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        host.moveSelection(on: "derby", by: -1)
        XCTAssertEqual(host.pane("derby").selectedRow, "b")
    }

    func testSelectionSurvivesARefreshThatKeepsTheRow() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        host.selectRow("b", on: "derby")
        host.finish("derby", .ok(document("""
            {"schema":1,"rows":[{"id":"b","title":"B moved up"},{"id":"a","title":"A"}]}
            """)))
        XCTAssertEqual(host.pane("derby").selectedRow, "b")
    }

    // A selection pointing at a row that's gone would draw a highlight nowhere
    // and make ⏎ do nothing.
    func testSelectionClearsWhenTheRowDisappears() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        host.selectRow("b", on: "derby")
        host.finish("derby", .ok(document("{\"schema\":1,\"rows\":[{\"id\":\"a\",\"title\":\"A\"}]}")))
        XCTAssertNil(host.pane("derby").selectedRow)
    }

    func testMovingWithNoRowsIsANoOp() {
        let (host, _, _) = host([manifest("derby")])
        host.moveSelection(on: "derby", by: 1)
        XCTAssertNil(host.pane("derby").selectedRow)
    }

    // MARK: - Key resolution

    func testADocumentLevelKey() {
        XCTAssertEqual(ExtensionHost.resolve(key: "r", in: twoRows, selectedRow: nil)?.action,
                       "refresh")
        XCTAssertNil(ExtensionHost.resolve(key: "r", in: twoRows, selectedRow: nil)?.row)
    }

    func testARowLevelKeyCarriesTheRow() {
        let hit = ExtensionHost.resolve(key: "return", in: twoRows, selectedRow: "a")
        XCTAssertEqual(hit?.action, "open")
        XCTAssertEqual(hit?.row, "a")
    }

    // ⏎ with nothing selected has no row to act on, and the document has no
    // return binding of its own — so it does nothing rather than guessing.
    func testReturnWithNoSelectionResolvesToNothing() {
        XCTAssertNil(ExtensionHost.resolve(key: "return", in: twoRows, selectedRow: nil))
    }

    // Row b has no bindings, so its selection must not inherit row a's.
    func testASelectedRowWithNoBindingFallsThroughToTheDocument() {
        XCTAssertNil(ExtensionHost.resolve(key: "return", in: twoRows, selectedRow: "b"))
        XCTAssertEqual(ExtensionHost.resolve(key: "r", in: twoRows, selectedRow: "b")?.action,
                       "refresh")
    }

    // MARK: - One in flight

    // Two concurrent spawns of the same script would race to publish, and the
    // loser's document would overwrite the winner's for no reason anyone could
    // see. The re-entrant runner stands in for the second keypress arriving
    // while the first invocation is still out.
    func testASecondInvocationWhileBusyIsIgnoredRatherThanQueued() {
        let recorder = Recorder()
        var host: ExtensionHost?
        let made = ExtensionHost(background: { $0() }, toMain: { $0() },
                                 runner: { manifest, action, row in
                                     recorder.calls.append((manifest.id, action, row))
                                     // Re-entrant: this is the press that lands
                                     // while the pane is still busy.
                                     host?.perform(action: "second", row: nil, on: manifest.id)
                                     return .ok(ExtensionDocument(schema: 1, state: .ok,
                                                                  message: nil, header: nil,
                                                                  rows: [], actions: []))
                                 })
        host = made
        made.load(.init(installed: [manifest("derby")]))
        made.perform(action: "first", row: nil, on: "derby")

        XCTAssertEqual(recorder.calls.map(\.action), ["first"])
        XCTAssertFalse(made.pane("derby").busy)
    }

    // Once it has returned, the next press goes through — the gate is "one in
    // flight", not "one ever".
    func testThePaneAcceptsWorkAgainOnceTheInvocationReturns() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby")], recorder: recorder,
                                result: { .transient("stub") })
        host.perform(action: "first", row: nil, on: "derby")
        host.perform(action: "second", row: nil, on: "derby")
        XCTAssertEqual(recorder.calls.map(\.action), ["first", "second"])
    }

    func testAKeyIsNotHandledWhileTheresNoDocument() {
        let (host, recorder, _) = host([manifest("derby")])
        host.selectRow("a", on: "derby")
        XCTAssertFalse(host.handle(key: "r", on: "derby"))
        XCTAssertTrue(recorder.calls.isEmpty)
    }

    // The case a user actually hits: holding a key while a slow spawn is out.
    // Covered only for the no-document half of the same guard until now.
    func testAKeyIsNotHandledWhileAnInvocationIsInFlight() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby")], recorder: recorder)
        host.finish("derby", .ok(twoRows))
        host.selectRow("a", on: "derby")

        var pane = host.pane("derby")
        pane.busy = true
        host.replacePaneForTesting(pane, on: "derby")

        XCTAssertFalse(host.handle(key: "return", on: "derby"))
        XCTAssertTrue(recorder.calls.isEmpty, "a keypress must not queue a second spawn")
    }

    // MARK: - The scheduled tick

    // isDue is tested as a predicate; this is the wiring that consults it.
    func testTickRefreshesOnlyTheExtensionsThatAreDue() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("due", refresh: "{\"intervalSeconds\":30}"),
                                 manifest("fresh", refresh: "{\"intervalSeconds\":30}"),
                                 manifest("nointerval")],
                                recorder: recorder)
        let now = Date()
        for (id, age) in [("due", -600.0), ("fresh", -1.0), ("nointerval", -600.0)] {
            var pane = host.pane(id)
            pane.attemptedAt = now.addingTimeInterval(age)
            pane.updatedAt = pane.attemptedAt
            host.replacePaneForTesting(pane, on: id)
        }
        host.tick(visibleTab: "due", now: now)
        XCTAssertEqual(recorder.calls.map(\.id), ["due"])
    }

    // whileFocusedOnly defaults on, so an extension whose tab isn't the visible
    // one must not be spawned by the tick at all.
    func testTickSkipsAFocusedOnlyExtensionThatIsNotTheVisibleTab() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":30}")],
                                recorder: recorder)
        let now = Date()
        var pane = host.pane("derby")
        pane.attemptedAt = now.addingTimeInterval(-600)
        host.replacePaneForTesting(pane, on: "derby")

        host.tick(visibleTab: nil, now: now)
        XCTAssertTrue(recorder.calls.isEmpty)

        host.tick(visibleTab: "derby", now: now)
        XCTAssertEqual(recorder.calls.map(\.id), ["derby"])
    }

    // MARK: - Glances

    private func badged(_ tone: String, text: String = "2 DUE", trailing: String? = "12m") -> ExtensionDocument {
        let trail = trailing.map { ",\"trailing\":\"\($0)\"" } ?? ""
        return document("""
            {"schema":1,"state":"ok","header":{"title":"Pylon","badge":{"text":"\(text)","tone":"\(tone)"}\(trail)},"rows":[]}
            """)
    }

    private func pane(showing document: ExtensionDocument?) -> ExtensionHost.Pane {
        var pane = ExtensionHost.Pane()
        pane.document = document
        return pane
    }

    func testAnOptedInExtensionsUrgentBadgeIsAGlance() {
        XCTAssertEqual(ExtensionHost.glance(for: manifest("pylon", glance: true),
                                            pane: pane(showing: badged("danger"))),
                       ExtensionGlance(id: "pylon", label: "pylon", text: "2 DUE",
                                       tone: .danger, trailing: "12m"))
        XCTAssertEqual(ExtensionHost.glance(for: manifest("pylon", glance: true),
                                            pane: pane(showing: badged("warning", trailing: nil)))?.tone,
                       .warning)
    }

    // A glance is a request to be looked at. "CLEAR" or a neutral count on the
    // widget all day is how a chip turns into wallpaper.
    func testOnlyWarningAndDangerBecomeGlances() {
        for tone in ["neutral", "success"] {
            XCTAssertNil(ExtensionHost.glance(for: manifest("pylon", glance: true),
                                              pane: pane(showing: badged(tone))), tone)
        }
    }

    func testAnExtensionThatDidNotOptInHasNoGlance() {
        XCTAssertNil(ExtensionHost.glance(for: manifest("derby"), pane: pane(showing: badged("danger"))))
    }

    func testNoDocumentMeansNoGlance() {
        XCTAssertNil(ExtensionHost.glance(for: manifest("pylon", glance: true), pane: pane(showing: nil)))
    }

    // Every scheduled refresh lands in finish(). Republishing an unchanged
    // glance each time would redraw the widget every minute for nothing.
    func testGlancesArePublishedWhenTheyChangeAndOnlyThen() {
        var published: [[ExtensionGlance]] = []
        let host = ExtensionHost(onGlancesChanged: { published.append($0) },
                                 background: { $0() }, toMain: { $0() },
                                 runner: { _, _, _ in .transient("stub") })
        host.load(.init(installed: [manifest("pylon", glance: true), manifest("derby")]))
        host.finish("pylon", .ok(badged("danger")))
        host.finish("pylon", .ok(badged("danger")))
        host.finish("derby", .ok(badged("danger")))
        host.finish("pylon", .ok(badged("success", text: "CLEAR", trailing: nil)))
        XCTAssertEqual(published.map { $0.map(\.id) }, [["pylon"], []])
    }

    // A failed refresh keeps the document on screen, marked stale; the glance
    // it came from stays with it rather than vanishing over one bad poll.
    func testAGlanceSurvivesATransientFailure() {
        let (host, _, _) = host([manifest("pylon", glance: true)])
        host.finish("pylon", .ok(badged("danger")))
        host.finish("pylon", .transient("exited 1"))
        XCTAssertEqual(host.glances.map(\.id), ["pylon"])
        XCTAssertEqual(host.glances.first?.stale, false, "one bad poll is ordinary")
    }

    // Two intervals without a good refresh and the countdown beside the badge
    // has stopped meaning anything. The badge stays, dimmed: a chip that
    // vanished would read as "all clear".
    func testAGlanceGoesStaleTwoIntervalsAfterItsLastGoodRefresh() {
        let pylon = manifest("pylon", refresh: #"{"intervalSeconds":60}"#, glance: true)
        var pane = pane(showing: badged("danger"))
        let refreshed = Date(timeIntervalSince1970: 1_000_000)
        pane.updatedAt = refreshed

        let current = ExtensionHost.glance(for: pylon, pane: pane, now: refreshed + 120)
        XCTAssertEqual(current?.stale, false)
        XCTAssertEqual(current?.trailing, "12m")

        let stale = ExtensionHost.glance(for: pylon, pane: pane, now: refreshed + 121)
        XCTAssertEqual(stale?.stale, true)
        XCTAssertEqual(stale?.text, "2 DUE")
        XCTAssertNil(stale?.trailing, "a countdown that has stopped is wrong")
    }

    // An extension nobody is polling sends nothing that would republish its
    // glance, so the ticker is what notices it going stale; and only once.
    func testTheTickerNoticesAGlanceGoingStale() {
        var published: [[ExtensionGlance]] = []
        let host = ExtensionHost(onGlancesChanged: { published.append($0) },
                                 background: { $0() }, toMain: { $0() },
                                 runner: { _, _, _ in .transient("stub") })
        host.load(.init(installed: [manifest(
            "pylon", refresh: #"{"intervalSeconds":60,"whileFocusedOnly":true}"#, glance: true)]))
        host.finish("pylon", .ok(badged("danger")))

        host.tick(visibleTab: nil, now: Date() + 60)
        host.tick(visibleTab: nil, now: Date() + 180)
        host.tick(visibleTab: nil, now: Date() + 240)

        XCTAssertEqual(published.map { $0.map(\.stale) }, [[false], [true]])
    }

    func testRemovingAnExtensionRemovesItsGlance() {
        var published: [[ExtensionGlance]] = []
        let host = ExtensionHost(onGlancesChanged: { published.append($0) },
                                 background: { $0() }, toMain: { $0() },
                                 runner: { _, _, _ in .transient("stub") })
        host.load(.init(installed: [manifest("pylon", glance: true)]))
        host.finish("pylon", .ok(badged("danger")))
        host.load(.init(installed: []))
        XCTAssertEqual(published.last, [])
    }

    func testAnUnboundKeyIsNotHandled() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .ok(twoRows))
        XCTAssertFalse(host.handle(key: "q", on: "derby"))
    }

    // MARK: - Scheduled refresh

    // `attemptedAt` is what scheduling reads; `updatedAt` defaults to matching
    // it so the common "last fetch succeeded" case stays readable at call sites.
    private func pane(updatedAt: Date?, attemptedAt: Date?? = nil,
                      busy: Bool = false) -> ExtensionHost.Pane {
        var pane = ExtensionHost.Pane()
        pane.updatedAt = updatedAt
        pane.attemptedAt = attemptedAt ?? updatedAt
        pane.busy = busy
        return pane
    }

    func testNoIntervalMeansNoScheduledRefresh() {
        let now = Date()
        XCTAssertFalse(ExtensionHost.isDue(manifest("derby"),
                                              pane: pane(updatedAt: now.addingTimeInterval(-3600)),
                                              visible: true, now: now))
    }

    func testAnExtensionIsDueOnceItsIntervalHasPassed() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30}")
        XCTAssertFalse(ExtensionHost.isDue(m, pane: pane(updatedAt: now.addingTimeInterval(-29)),
                                              visible: true, now: now))
        XCTAssertTrue(ExtensionHost.isDue(m, pane: pane(updatedAt: now.addingTimeInterval(-31)),
                                             visible: true, now: now))
    }

    // Polling a remote service to update a view nobody can see spends battery
    // and rate limit for nothing.
    func testAFocusedOnlyExtensionIsNotDueWhileItsTabIsOutOfSight() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30}")
        XCTAssertFalse(ExtensionHost.isDue(m, pane: pane(updatedAt: now.addingTimeInterval(-60)),
                                              visible: false, now: now))
    }

    func testAnExtensionThatOptedOutOfFocusGatingPollsEitherWay() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30,\"whileFocusedOnly\":false}")
        XCTAssertTrue(ExtensionHost.isDue(m, pane: pane(updatedAt: now.addingTimeInterval(-60)),
                                             visible: false, now: now))
    }

    // The first fetch belongs to onOpen or to the user; the interval measures
    // the age of a document, and a pane with none has nothing to age.
    // The bug this split exists for: scheduling off updatedAt alone left a
    // failing extension permanently overdue, so its interval collapsed to the
    // ticker's 5s cadence and stayed there — measured at 18 spawns in 120s for a
    // 30s interval. A failed attempt has to restart the clock like a successful
    // one.
    func testAFailedFetchStillRestartsTheInterval() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30}")
        var pane = ExtensionHost.Pane()
        pane.updatedAt = now.addingTimeInterval(-3600)   // last success, long ago
        pane.attemptedAt = now.addingTimeInterval(-5)    // just failed
        XCTAssertFalse(ExtensionHost.isDue(m, pane: pane, visible: true, now: now),
                       "a just-failed extension must wait out its interval, not retry every tick")

        pane.attemptedAt = now.addingTimeInterval(-31)
        XCTAssertTrue(ExtensionHost.isDue(m, pane: pane, visible: true, now: now))
    }

    // Driven through the real path rather than the predicate, so the wiring in
    // finish() is what's under test.
    func testFinishRecordsAnAttemptWhateverTheOutcome() {
        let (host, _, _) = host([manifest("derby")])
        host.finish("derby", .transient("exited 3"))
        XCTAssertNotNil(host.pane("derby").attemptedAt, "a failure is still an attempt")
        XCTAssertNil(host.pane("derby").updatedAt, "but it is not a success")
    }

    func testAPaneThatHasNeverSucceededIsNotDue() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30}")
        XCTAssertFalse(ExtensionHost.isDue(m, pane: pane(updatedAt: nil),
                                              visible: true, now: now))
    }

    // A background extension polls so that it can act while nobody is looking.
    // Leaving its first run to onOpen meant it did nothing after every launch
    // until somebody happened to open its tab.
    func testABackgroundExtensionIsDueBeforeItsFirstAttempt() {
        let now = Date()
        let m = manifest("pylon", refresh: "{\"intervalSeconds\":60,\"whileFocusedOnly\":false}")
        XCTAssertTrue(ExtensionHost.isDue(m, pane: pane(updatedAt: nil),
                                             visible: false, now: now))
        XCTAssertFalse(ExtensionHost.isDue(m, pane: pane(updatedAt: nil, busy: true),
                                              visible: false, now: now),
                       "still one invocation at a time")
    }

    func testTheFirstTickAfterLaunchStartsABackgroundExtensionWithItsTabClosed() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("pylon", refresh: "{\"intervalSeconds\":60,\"whileFocusedOnly\":false}"),
                                 manifest("derby", refresh: "{\"intervalSeconds\":30}")],
                                recorder: recorder)
        host.tick(visibleTab: nil, now: Date())
        XCTAssertEqual(recorder.calls.map(\.id), ["pylon"],
                       "a focused-only extension still waits for its tab")
    }

    // A manifest is floored at parse time, but isDue is a pure static that has
    // to hold on its own — a zero interval makes `now - attemptedAt >= 0`
    // unconditionally true, so the extension re-spawns on every single tick.
    func testANonPositiveIntervalNeverBecomesDue() {
        let now = Date()
        for interval in [0, -5] {
            let m = ExtensionManifest(
                id: "derby", name: "D", version: "1", schema: 1,
                tab: .init(label: "D"), run: "./run", requires: [], config: [],
                refresh: .init(onOpen: true, intervalSeconds: interval, whileFocusedOnly: false))
            XCTAssertFalse(ExtensionHost.isDue(m,
                                               pane: pane(updatedAt: now.addingTimeInterval(-600)),
                                               visible: true, now: now),
                           "interval \(interval) must never schedule")
        }
    }

    func testABusyPaneIsNotDue() {
        let now = Date()
        let m = manifest("derby", refresh: "{\"intervalSeconds\":30}")
        XCTAssertFalse(ExtensionHost.isDue(m,
                                              pane: pane(updatedAt: now.addingTimeInterval(-60),
                                                         busy: true),
                                              visible: true, now: now))
    }

    // A click on a footer hint has to send what the keypress would. resolve()
    // reads a row action as belonging to the selected row and a document action
    // as belonging to none, so the pairing the footer renders must agree — a
    // document action sent with a row id would spawn `--action refresh --row x`
    // for a row the action was never about.
    func testADocumentActionCarriesNoRowAndARowActionCarriesItsOwn() {
        let json = """
            {"schema":1,
             "rows":[{"id":"h1","title":"A","actions":[{"id":"open","label":"Open","key":"o"}]}],
             "actions":[{"id":"refresh","label":"Sync now","key":"r"}]}
            """
        guard case .success(let document) = ExtensionDocument.parse(Data(json.utf8)) else {
            return XCTFail("fixture didn't parse")
        }
        XCTAssertEqual(ExtensionHost.resolve(key: "r", in: document, selectedRow: "h1")?.row, nil)
        XCTAssertEqual(ExtensionHost.resolve(key: "o", in: document, selectedRow: "h1")?.row, "h1")
        // With nothing selected a row action isn't reachable at all.
        XCTAssertNil(ExtensionHost.resolve(key: "o", in: document, selectedRow: nil))
    }

    // MARK: - Opening a tab

    func testOpeningATabRefreshesItUnlessTheManifestOptedOut() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby"),
                                 manifest("radar", refresh: "{\"onOpen\":false}")],
                                recorder: recorder)
        host.tabAppeared("derby")
        host.tabAppeared("radar")
        XCTAssertEqual(recorder.calls.map(\.id), ["derby"])
    }

    // The panel is an NSPanel that is ordered out, not torn down, so its SwiftUI
    // tree survives being hidden and `onAppear` — the only thing that calls
    // tabAppeared — does not fire again when it comes back. Reopening onto a tab
    // you were already on is therefore not an "open" as far as the host is
    // concerned, and the pane shows whatever it last fetched.
    //
    // This asks whether the scheduled refresh covers that gap on its own.
    // Coming on screen respects the cadence the manifest asked for, whether it
    // was a tab switch, the panel returning, or the pill expanding. The view
    // cannot tell those apart — in compact mode the pane leaves the tree
    // entirely when the pill collapses, so expanding fires onAppear exactly as
    // switching tabs does — and an earlier version exempting "switches" put the
    // exemption on the path everyone uses.
    //
    // The floor is the manifest's own interval, not
    // ExtensionManifest.minimumIntervalSeconds. Those are different numbers:
    // the minimum is the fastest any extension is *permitted* to poll, not what
    // this one chose. An extension asking for 600s against a rate-limited API
    // was spawned every 5s by someone pressing the hotkey.
    func testComingOnScreenRespectsTheManifestsOwnInterval() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                recorder: recorder)
        let now = Date()
        host.tabAppeared("derby", now: now)
        settle(host, "derby")
        XCTAssertEqual(recorder.calls.count, 1)

        // Well past the schema minimum, nowhere near what the extension asked
        // for: the old floor spawned here, 120x the declared cadence.
        host.tabAppeared("derby", now: now.addingTimeInterval(30))
        XCTAssertEqual(recorder.calls.count, 1)

        host.tabAppeared("derby", now: now.addingTimeInterval(601))
        XCTAssertEqual(recorder.calls.count, 2)
    }

    // A pane with nothing to show is not protected by the floor. The floor
    // stops a window appearing from spawning a script redundantly, and
    // retrying a failed fetch is not redundant — it is why someone is looking
    // at the tab again. Switching away and back is what people try first, and
    // it worked before the floor existed.
    func testAFailedPaneRetriesOnEveryAppearance() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                recorder: recorder,
                                result: { .transient("the derby took too long to answer") })
        let now = Date()
        host.tabAppeared("derby", now: now)
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertNil(host.pane("derby").document, "nothing to show")

        // Well inside the floor, which would otherwise suppress this for ten
        // minutes.
        host.tabAppeared("derby", now: now.addingTimeInterval(2))
        XCTAssertEqual(recorder.calls.count, 2, "a broken pane must keep retrying")
    }

    // Not every documentless pane. A missing script or a document that does not
    // parse will not come good by being run again on every panel appearance;
    // those want the extension fixed, and retrying them is churn.
    func testAPermanentlyBrokenPaneIsStillFloored() {
        for result in [ExtensionRuntime.Fetch.missing("no run script"),
                       .malformed("not valid JSON")] {
            let recorder = Recorder()
            let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                    recorder: recorder, result: { result })
            let now = Date()
            host.tabAppeared("derby", now: now)
            XCTAssertEqual(recorder.calls.count, 1)
            XCTAssertNil(host.pane("derby").document)

            host.tabAppeared("derby", now: now.addingTimeInterval(2))
            XCTAssertEqual(recorder.calls.count, 1, "\(result) must not retry on every appearance")
        }
    }

    // And a pane that recovers stops being treated as retryable.
    func testASuccessfulFetchClearsTheRetryFlag() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                recorder: recorder, result: { .transient("timed out") })
        let now = Date()
        host.tabAppeared("derby", now: now)
        XCTAssertTrue(host.pane("derby").lastFailureWasTransient)

        settle(host, "derby")
        XCTAssertFalse(host.pane("derby").lastFailureWasTransient)
        host.tabAppeared("derby", now: now.addingTimeInterval(2))
        XCTAssertEqual(recorder.calls.count, 1, "a healthy pane is floored again")
    }

    // Once there is something to show, the floor applies again — including to a
    // pane showing older data after a transient failure, which is data.
    func testAPaneWithSomethingToShowIsFlooredAgain() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                recorder: recorder)
        let now = Date()
        host.tabAppeared("derby", now: now)
        settle(host, "derby")
        XCTAssertEqual(recorder.calls.count, 1)

        host.tabAppeared("derby", now: now.addingTimeInterval(2))
        XCTAssertEqual(recorder.calls.count, 1)
    }

    // A pane the floor can protect: it has something to show.
    private func settle(_ host: ExtensionHost, _ id: String) {
        host.finish(id, .ok(ExtensionDocument(schema: 1, state: .ok, message: nil,
                                              header: nil, rows: [], actions: [])))
    }

    // MARK: - Superseding what is on screen

    // Opening the tab onto the previous document and having it swap a second
    // later reads as the pane changing its mind. For the Derby it was worse
    // than stale numbers: the old document was a race that had since finished,
    // so the pane showed one race and silently became another.
    //
    // Observed from inside the runner rather than after it: this harness runs
    // the spawn synchronously, so `finish` clears the flag before a plain
    // assertion could see it. What the pane renders while the fetch is in
    // flight is the whole question here.
    func testOpeningATabSupersedesTheDocumentItFinds() {
        var observed: [Bool] = []
        var hostRef: ExtensionHost?
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                result: {
                                    observed.append(hostRef?.pane("derby").supersedingFetch ?? false)
                                    return .ok(ExtensionDocument(schema: 1, state: .ok,
                                                                 message: nil, header: nil,
                                                                 rows: [], actions: []))
                                })
        hostRef = host
        let now = Date()

        // First open: nothing on screen, so nothing to supersede.
        host.tabAppeared("derby", now: now)
        XCTAssertEqual(observed, [false])

        // Past the floor, so opening it again really does spawn — and this time
        // there is a document to replace.
        host.replacePaneForTesting(busyless(host.pane("derby"),
                                            attemptedAt: now.addingTimeInterval(-601)),
                                   on: "derby")
        host.tabAppeared("derby", now: now)
        XCTAssertEqual(observed, [false, true],
                       "the pane must show loading, not last time's race")
        // And it is cleared once the fetch lands.
        XCTAssertFalse(host.pane("derby").supersedingFetch)
    }

    // Nothing on screen means nothing to supersede — the cold state is already
    // what gets drawn, and flagging it would say "replacing" about an empty
    // pane.
    func testAColdPaneHasNothingToSupersede() {
        let (host, _, _) = host([manifest("derby")])
        host.tabAppeared("derby")
        XCTAssertFalse(host.pane("derby").supersedingFetch)
    }

    // The scheduled poll never supersedes. Blanking the pane every interval
    // while somebody is watching it is the periodic flicker this pane had once
    // already.
    //
    // Observed inside the runner, like its neighbours: checking the flag after
    // `tick` reads it once `finish` has already cleared it, which is true
    // whatever the poll did. An earlier version of this test did exactly that
    // and a mutation making the poll supersede survived it — reinstating the
    // flicker while the suite stayed green.
    func testTheScheduledPollLeavesWhatIsOnScreenAlone() {
        var observed: [Bool] = []
        var hostRef: ExtensionHost?
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":30}")],
                                result: {
                                    observed.append(hostRef?.pane("derby").supersedingFetch ?? false)
                                    return .ok(ExtensionDocument(schema: 1, state: .ok,
                                                                 message: nil, header: nil,
                                                                 rows: [], actions: []))
                                })
        hostRef = host
        let now = Date()
        host.tabAppeared("derby", now: now)
        host.replacePaneForTesting(busyless(host.pane("derby"),
                                            attemptedAt: now.addingTimeInterval(-60)),
                                   on: "derby")

        host.tick(visibleTab: "derby", now: now)
        XCTAssertEqual(observed.count, 2, "the poll ran")
        XCTAssertFalse(observed[1],
                       "a poll must not blank the pane somebody is watching")
    }

    // A fetch that fails has superseded nothing, so the previous document comes
    // back with its stale marker rather than the pane sitting on "Loading…".
    func testAFailedSupersedingFetchGivesTheDocumentBack() {
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")])
        let now = Date()
        host.tabAppeared("derby", now: now)
        settle(host, "derby")
        host.replacePaneForTesting(busyless(host.pane("derby"),
                                            attemptedAt: now.addingTimeInterval(-601)),
                                   on: "derby")

        // The pane is mid-supersede, which is the state the view draws loading
        // for; the fetch then fails.
        var mid = host.pane("derby")
        mid.supersedingFetch = true
        host.replacePaneForTesting(mid, on: "derby")

        host.finish("derby", .transient("timed out"))
        XCTAssertFalse(host.pane("derby").supersedingFetch,
                       "a failed fetch has superseded nothing")
        XCTAssertNotNil(host.pane("derby").document,
                        "the previous document comes back rather than Loading… forever")
    }

    private func busyless(_ pane: ExtensionHost.Pane, attemptedAt: Date) -> ExtensionHost.Pane {
        var copy = pane
        copy.busy = false
        copy.attemptedAt = attemptedAt
        return copy
    }

    // ⌘R is the deliberate override, and the only refresh an extension that
    // declares no actions of its own has once the floor is in place.
    func testForceRefreshIgnoresTheFloor() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":600}")],
                                recorder: recorder)
        host.tabAppeared("derby")
        settle(host, "derby")
        XCTAssertEqual(recorder.calls.count, 1)

        host.forceRefresh("derby")
        XCTAssertEqual(recorder.calls.count, 2, "⌘R must not be floored")
    }

    // It is an override of the floor, not of everything: a spawn already in
    // flight still wins, because two at once is what busy exists to prevent.
    //
    // The pane is made busy directly because this harness runs the runner
    // synchronously — `tabAppeared` would complete the fetch inline and clear
    // busy before the second call, which is the one case the real async path
    // has and this one does not.
    func testForceRefreshStillYieldsToAFetchInFlight() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby")], recorder: recorder)
        var busy = ExtensionHost.Pane()
        busy.busy = true
        host.replacePaneForTesting(busy, on: "derby")

        host.forceRefresh("derby")
        XCTAssertTrue(recorder.calls.isEmpty, "a spawn in flight still wins")
    }

    // A view's Debug entry is `run --action <id>` with no row, and is refused
    // when the manifest doesn't declare it or the pane is already busy.
    func testAViewsDebugEntryRunsItWithTheActionAndReportsWhetherItRan() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", debug: #"[{"id":"preview:start","label":"Starting now"}]"#)],
                                recorder: recorder)
        XCTAssertEqual(host.debugMenus.map(\.id), ["derby"])
        XCTAssertFalse(host.performDebug("rm-everything", on: "derby"), "only declared entries")
        XCTAssertTrue(recorder.calls.isEmpty)

        XCTAssertTrue(host.performDebug("preview:start", on: "derby"))
        XCTAssertEqual(recorder.calls.count, 1)
        XCTAssertEqual(recorder.calls.first?.action, "preview:start")
        XCTAssertNil(recorder.calls.first?.row)

        var busy = ExtensionHost.Pane()
        busy.busy = true
        host.replacePaneForTesting(busy, on: "derby")
        XCTAssertFalse(host.performDebug("preview:start", on: "derby"), "a busy pane drops it")
        XCTAssertEqual(recorder.calls.count, 1)
    }

    func testARemovedViewOffersNoDebugEntries() {
        let (host, _, _) = host([manifest("derby", debug: #"[{"id":"a","label":"A"}]"#)])
        host.load(.init(installed: []))
        XCTAssertTrue(host.debugMenus.isEmpty)
        XCTAssertFalse(host.performDebug("a", on: "derby"))
    }

    func testTheReopenFloorIsTheManifestsInterval() {
        XCTAssertEqual(ExtensionHost.reopenFloor(manifest("a", refresh: "{\"intervalSeconds\":600}")),
                       600)
        // No interval to read, so the schema minimum is the only sensible value.
        XCTAssertEqual(ExtensionHost.reopenFloor(manifest("b", refresh: "{\"onOpen\":true}")),
                       ExtensionManifest.minimumIntervalSeconds)
        // A declared interval below the minimum is clamped at parse time, so it
        // can never produce a floor under it.
        XCTAssertEqual(ExtensionHost.reopenFloor(manifest("c", refresh: "{\"intervalSeconds\":1}")),
                       ExtensionManifest.minimumIntervalSeconds)
    }

    // An extension that asks only for onOpen has no schedule to fall back on,
    // so showing the panel onto its tab is the only thing that can refresh it.
    func testATabWithNoScheduleStillRefreshesWhenThePanelComesBack() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"onOpen\":true}")],
                                recorder: recorder)
        let now = Date()
        host.tabAppeared("derby")
        settle(host, "derby")
        XCTAssertEqual(recorder.calls.count, 1)

        // Hidden for ten minutes. No interval, so no tick will ever help.
        var later = now
        for _ in 0..<120 {
            later = later.addingTimeInterval(5)
            host.tick(visibleTab: nil, now: later)
        }
        XCTAssertEqual(recorder.calls.count, 1)

        host.tabAppeared("derby", now: later)
        XCTAssertEqual(recorder.calls.count, 2,
                       "showing the panel is the only refresh this extension gets")
    }

    // The reported bug, end to end. An earlier version of this test drove only
    // `tick` and so passed identically without the fix — it was exercising the
    // pre-existing schedule, not the new path.
    func testReopeningOntoATabYouWereAlreadyOnRefetchesWithoutAKeypress() {
        let recorder = Recorder()
        let (host, _, _) = host([manifest("derby", refresh: "{\"intervalSeconds\":30}")],
                                recorder: recorder)
        host.tabAppeared("derby")
        settle(host, "derby")
        XCTAssertEqual(recorder.calls.count, 1)

        // Hidden for five minutes: whileFocusedOnly means no polling, by design.
        var now = Date()
        for _ in 0..<60 {
            now = now.addingTimeInterval(5)
            host.tick(visibleTab: nil, now: now)
        }
        XCTAssertEqual(recorder.calls.count, 1, "a hidden pane must not poll")

        // The panel comes back. onAppear does not fire — the view never left
        // the tree — so this call is the only thing standing between the user
        // and stale numbers.
        host.tabAppeared("derby", now: now.addingTimeInterval(5))
        XCTAssertEqual(recorder.calls.count, 2)
    }
}
