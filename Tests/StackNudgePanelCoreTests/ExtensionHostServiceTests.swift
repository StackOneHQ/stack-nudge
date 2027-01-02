import XCTest

@testable import StackNudgePanelCore

// The host's side of service extensions: which ones it runs and with what
// grant, where their documents and signals go, and when their processes stop.
// Real supervisors on the fake clock and spawner, driven through load() and the
// fake process, so these go through the same paths the app does.
@MainActor
final class ExtensionHostServiceTests: XCTestCase {

    private var spawner = FakeSpawner()
    private var clock = FakeScheduler()
    private var tiers: [String: ExtensionTier] = [:]
    private var fetches: [String] = []

    private func manifest(_ id: String, mode: String = "service", version: String = "1",
                          capabilities: [String] = [], glance: Bool = false,
                          debug: String = "[]") -> ExtensionManifest {
        let list = capabilities.map { "\"\($0)\"" }.joined(separator: ",")
        guard case .success(let m) = ExtensionManifest.parse(Data("""
            {"id":"\(id)","name":"\(id)","version":"\(version)","schema":2,"mode":"\(mode)",
             "capabilities":[\(list)],"glance":\(glance),"debug":\(debug)}
            """.utf8)) else { fatalError("fixture manifest didn't parse") }
        return m
    }

    private var logged: [String] = []

    private func host(signals: SignalRegistry = SignalRegistry()) -> ExtensionHost {
        ExtensionHost(background: { $0() }, toMain: { $0() },
                      runner: { [unowned self] manifest, _, _ in
                          self.fetches.append(manifest.id)
                          return .transient("stub")
                      },
                      tiers: { [unowned self] in self.tiers },
                      signals: signals,
                      makeSupervisor: { [unowned self] manifest, granted, onEvent in
                          ServiceSupervisor.fake(id: manifest.id, granted: granted,
                                                 spawner: self.spawner, scheduler: self.clock,
                                                 onEvent: onEvent)
                      },
                      writeLog: { [unowned self] in self.logged.append($0) },
                      now: { [unowned self] in self.clock.now() })
    }

    private func hello(_ process: FakeProcess) -> [String]? {
        process.messages.first?["capabilities"] as? [String]
    }

    // MARK: - Which ones run

    func testAServiceAtServiceTierRunsWithTheGrantItsTierAllows() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["event:idle", "signal:presence"])]))
        XCTAssertEqual(spawner.spawned("away").count, 1)
        XCTAssertEqual(hello(spawner.last), ["event:idle"])
        XCTAssertEqual(host.services["away"], .starting)
        XCTAssertEqual(host.manifests.map(\.id), ["away"])
    }

    // Its `run` was written to stay up, so it can't be run as a view instead.
    func testAServiceAtViewTierIsRefusedWithAReason() {
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        XCTAssertEqual(spawner.spawned.count, 0)
        XCTAssertEqual(host.manifests, [])
        XCTAssertEqual(host.refused.map(\.id), ["away"])
        XCTAssertTrue(host.refused.first?.reason.contains("service tier") == true,
                      host.refused.first?.reason ?? "")
    }

    // View extensions don't get a supervisor, whatever their tier, and still
    // fetch the way they always have.
    func testAViewExtensionIsUntouched() {
        tiers = ["derby": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("derby", mode: "view")]))
        XCTAssertEqual(spawner.spawned.count, 0)
        XCTAssertEqual(host.services, [:])
        host.tabAppeared("derby")
        XCTAssertEqual(fetches, ["derby"])
    }

    // Opening the tab, ⌘R and an action key all spawn `run` for a view. For a
    // service they'd start a second copy, so they don't: the key goes to the
    // running process as an `action` line instead.
    func testAServiceIsNeverRunAsAOneShotFetch() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"actions":[{"id":"go","label":"Go","key":"g"}]}}"#)
        host.tabAppeared("away")
        host.forceRefresh("away")
        XCTAssertTrue(host.handle(key: "g", on: "away"))
        host.tick(visibleTab: "away", now: Date().addingTimeInterval(3600))
        XCTAssertEqual(fetches, [])
        XCTAssertEqual(spawner.spawned.count, 1)
    }

    // The selected row's binding wins, as on a view, and the row goes with it.
    // A key the document doesn't bind sends nothing.
    func testAKeyOnAServiceTabIsSentAsAnActionForTheSelectedRow() {
        tiers = ["exchange": .service]
        let host = host()
        host.load(.init(installed: [manifest("exchange")]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"rows":[{"id":"d1","title":"Reply","actions":[{"id":"approve","label":"Approve","key":"return"}]}],"actions":[{"id":"sync","label":"Sync","key":"s"},{"id":"all","label":"All","key":"return"}]}}"#)
        host.selectRow("d1", on: "exchange")
        XCTAssertTrue(host.handle(key: "return", on: "exchange"))
        XCTAssertTrue(host.handle(key: "s", on: "exchange"))
        XCTAssertFalse(host.handle(key: "x", on: "exchange"))
        let sent = spawner.last.messages.filter { $0["type"] as? String == "action" }
        XCTAssertEqual(sent.map { $0["id"] as? String }, ["approve", "sync"])
        XCTAssertEqual(sent.map { $0["row"] as? String }, ["d1", nil])
    }

    // While it restarts the tab still shows the old document, but a key sends
    // nothing: that document came from a process that has gone.
    func testAKeyOnARestartingServiceSendsNothing() {
        tiers = ["exchange": .service]
        let host = host()
        host.load(.init(installed: [manifest("exchange")]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"actions":[{"id":"sync","label":"Sync","key":"s"}]}}"#)
        let first = spawner.last
        first.exit(.exited(1))
        XCTAssertNotNil(host.pane("exchange").document)
        XCTAssertFalse(host.handle(key: "s", on: "exchange"))
        XCTAssertTrue(first.messages.filter { $0["type"] as? String == "action" }.isEmpty)
    }

    // Running again, the tab still shows the dead process's document until
    // the new one sends its own, and a key resolved against it would reach a
    // process that never offered that action.
    func testAKeyWaitsForTheRestartedProcesssOwnDocument() {
        tiers = ["exchange": .service]
        let host = host()
        host.load(.init(installed: [manifest("exchange")]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"actions":[{"id":"sync","label":"Sync","key":"s"}]}}"#)
        spawner.last.exit(.exited(1))
        if case .restarting(let delay) = host.services["exchange"] { clock.advance(delay) }
        let second = spawner.last
        second.ready()
        XCTAssertEqual(host.services["exchange"], .running)
        XCTAssertNotNil(host.pane("exchange").document)
        XCTAssertFalse(host.tabKeys("exchange").actions)
        XCTAssertFalse(host.handle(key: "s", on: "exchange"))
        second.say(#"{"type":"document","document":{"schema":1,"actions":[{"id":"sync","label":"Sync","key":"s"}]}}"#)
        XCTAssertTrue(host.handle(key: "s", on: "exchange"))
        XCTAssertEqual(second.messages.filter { $0["type"] as? String == "action" }.count, 1)
    }

    // MARK: - Documents

    func testADocumentFillsThePaneLikeAFetchDoes() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        XCTAssertEqual(host.pane("away").status, .loading)
        spawner.last.ready()
        spawner.last.document("At desk")
        XCTAssertEqual(host.pane("away").document?.header?.title, "At desk")
        XCTAssertEqual(host.pane("away").status, .idle)
        spawner.last.document("Away")
        XCTAssertEqual(host.pane("away").document?.header?.title, "Away")
    }

    func testAMalformedDocumentBreaksThePaneAsTheExtensionsBug() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":7}}"#)
        guard case .broken = host.pane("away").status else {
            return XCTFail("\(host.pane("away").status)")
        }
    }

    // A crash keeps the last document and marks it stale while it restarts;
    // giving up says so, with the last exit status.
    func testACrashMarksTheDocumentStaleAndGivingUpBreaksThePane() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        spawner.last.ready()
        spawner.last.document("At desk")
        spawner.last.exit(.exited(2))
        XCTAssertEqual(host.pane("away").status, .stale("restarting in 1s"))
        XCTAssertEqual(host.pane("away").document?.header?.title, "At desk")
        for _ in 0..<4 {
            guard case .restarting(let delay) = host.services["away"] else {
                return XCTFail("\(String(describing: host.services["away"]))")
            }
            clock.advance(delay)
            spawner.last.exit(.exited(2))
        }
        XCTAssertEqual(host.services["away"], .broken(.exited(2)))
        guard case .broken(let why) = host.pane("away").status else {
            return XCTFail("\(host.pane("away").status)")
        }
        XCTAssertTrue(why.contains("exited 2"), why)
    }

    // A service sends a document when something changes, so its glance stays
    // fresh for as long as the process is up, not for a couple of intervals.
    func testAServicesGlanceGoesStaleWithItsProcessNotWithTime() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away", glance: true)]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"header":{"title":"Away","badge":{"text":"AWAY","tone":"warning"}}}}"#)
        XCTAssertEqual(host.glances(now: Date().addingTimeInterval(3600)).map(\.stale), [false])
        spawner.last.exit(.exited(1))
        XCTAssertEqual(host.glances(now: Date()).map(\.stale), [true])
    }

    // MARK: - Signals

    func testASignalFromTheHolderReachesTheRegistry() {
        tiers = ["away": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"])]))
        XCTAssertEqual(hello(spawner.last), ["signal:presence"])
        spawner.last.ready()
        spawner.last.say(#"{"type":"signal","name":"presence","value":"away"}"#)
        XCTAssertEqual(host.signals.value(.presence), "away")
        XCTAssertEqual(host.signals.holders[.presence], "away")
    }

    // Below trusted, signal:presence isn't granted, so the signal is refused
    // before it gets anywhere near the registry.
    func testASignalWithoutTheGrantChangesNothing() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"])]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"signal","name":"presence","value":"away"}"#)
        XCTAssertEqual(host.signals.value(.presence), "present")
        XCTAssertNil(host.signals.holders[.presence])
    }

    // A service sending refused signals as fast as its rate limit allows gets
    // a few clean lines in the log, not one per message with its text intact.
    func testRefusedSignalsCantFloodOrForgeTheLog() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"])]))
        spawner.last.ready()
        let name = "x\\nstack-nudge: forged" + String(repeating: "y", count: 4000)
        for _ in 0..<30 {
            spawner.last.say(#"{"type":"signal","name":"\#(name)","value":"away"}"#)
        }
        XCTAssertEqual(logged.count, ExtensionLog.linesPerMinute)
        for line in logged {
            XCTAssertEqual(line.filter { $0 == "\n" }.count, 1, line)
            XCTAssertLessThan(line.count, ExtensionLog.maxLength + 50)
        }
        _ = host
    }

    // With nobody on record, the first by id gets it, whatever order they
    // were found in, and the second isn't told it has it.
    func testWithNoRecordTheSignalGoesToTheFirstByID() {
        tiers = ["away": .trusted, "radar": .trusted]
        for order in [["away", "radar"], ["radar", "away"]] {
            spawner = FakeSpawner()
            let host = host()
            host.load(.init(installed: order.map { manifest($0, capabilities: ["signal:presence"]) }))
            XCTAssertEqual(host.signals.holders[.presence], "away", "\(order)")
            XCTAssertEqual(hello(spawner.spawned("radar")[0]), [])
            XCTAssertEqual(host.signals.refusals["radar"],
                           .heldByAnother(signal: "presence", holder: "away"))
        }
    }

    // On record, the holder keeps it across a relaunch even though another
    // extension would come first by id.
    func testTheRecordedHolderKeepsTheSignal() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("signals-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent(".signals.json").path
        try #"{"presence":"radar"}"#.write(toFile: path, atomically: true, encoding: .utf8)

        tiers = ["away": .trusted, "radar": .trusted]
        let host = host(signals: SignalRegistry(path: path))
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"]),
                                    manifest("radar", capabilities: ["signal:presence"])]))
        XCTAssertEqual(host.signals.holders[.presence], "radar")
        XCTAssertEqual(hello(spawner.spawned("radar")[0]), ["signal:presence"])
        XCTAssertEqual(hello(spawner.spawned("away")[0]), [])
    }

    // The holder removed: the record goes, and the one that was refused is
    // restarted with the signal it asked for.
    func testRemovingTheHolderHandsTheSignalToTheNextOne() {
        tiers = ["away": .trusted, "radar": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"]),
                                    manifest("radar", capabilities: ["signal:presence"])]))
        spawner.spawned.forEach { $0.ready() }
        host.load(.init(installed: [manifest("radar", capabilities: ["signal:presence"])]))
        XCTAssertNil(host.signals.holders[.presence])
        XCTAssertEqual(spawner.spawned("radar")[0].types.last, "stop")
        spawner.spawned("away")[0].exit(.exited(0))
        spawner.spawned("radar")[0].exit(.exited(0))
        XCTAssertEqual(spawner.spawned("radar").count, 2)
        XCTAssertEqual(hello(spawner.spawned("radar")[1]), ["signal:presence"])
        XCTAssertEqual(host.signals.holders[.presence], "radar")
    }

    func testACrashResetsTheSignalToNeutral() {
        tiers = ["away": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"])]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"signal","name":"presence","value":"away"}"#)
        spawner.last.exit(.signalled(SIGSEGV))
        XCTAssertEqual(host.signals.value(.presence), "present")
        XCTAssertEqual(host.signals.holders[.presence], "away")
    }

    // MARK: - Stopping

    // Removed: told to stop, and its signal is released at once rather than
    // when the process finally goes.
    func testRemovingAServiceStopsItAndReleasesItsSignal() {
        tiers = ["away": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence"])]))
        let process = spawner.last
        process.ready()
        process.say(#"{"type":"signal","name":"presence","value":"away"}"#)
        host.load(.init(installed: []))
        XCTAssertEqual(process.types.last, "stop")
        XCTAssertEqual(host.signals.value(.presence), "present")
        XCTAssertNil(host.signals.holders[.presence])
        XCTAssertNil(host.services["away"])
        process.exit(.exited(0))
        clock.advance(3600)
        XCTAssertEqual(spawner.spawned.count, 1)
        XCTAssertEqual(process.signals, [])
    }

    // Updated: the new version starts only once the old one has gone, so there
    // is never more than one process for an extension.
    func testAnUpdateStartsTheNewProcessOnlyAfterTheOldOneExits() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away", version: "1")]))
        let old = spawner.last
        old.ready()
        host.load(.init(installed: [manifest("away", version: "2")]))
        XCTAssertEqual(old.types.last, "stop")
        XCTAssertEqual(spawner.spawned.count, 1)
        clock.advance(5)
        XCTAssertEqual(old.signals, [SIGTERM, SIGKILL])
        old.exit(.signalled(SIGKILL))
        XCTAssertEqual(spawner.spawned.count, 2)
        XCTAssertEqual(host.services["away"], .starting)
    }

    // An unchanged reload leaves a running service alone.
    func testReloadingWithNothingChangedKeepsItRunning() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        spawner.last.ready()
        host.load(.init(installed: [manifest("away")]))
        XCTAssertEqual(spawner.spawned.count, 1)
        XCTAssertFalse(spawner.last.types.contains("stop"))
    }

    // A demotion takes effect at once: restarted with the smaller grant, or
    // stopped and refused when it no longer has the tier for service mode.
    func testAChangeOfTierRestartsWithTheNewGrant() {
        tiers = ["away": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence", "event:idle"])]))
        spawner.last.ready()
        tiers = ["away": .service]
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence", "event:idle"])]))
        spawner.last.exit(.exited(0))
        XCTAssertEqual(spawner.spawned.count, 2)
        XCTAssertEqual(hello(spawner.last), ["event:idle"])

        spawner.last.ready()
        tiers = [:]
        host.load(.init(installed: [manifest("away", capabilities: ["signal:presence", "event:idle"])]))
        XCTAssertEqual(spawner.last.types.last, "stop")
        spawner.last.exit(.exited(0))
        XCTAssertEqual(spawner.spawned.count, 2)
        XCTAssertEqual(host.refused.map(\.id), ["away"])
    }

    // Saving a service's settings tells the running process; it isn't
    // restarted, and a view extension still just runs again.
    func testSavedConfigReachesARunningServiceWithoutARestart() {
        tiers = ["probe": .service]
        guard case .success(let probe) = ExtensionManifest.parse(Data("""
            {"id":"probe","name":"Probe","version":"1","schema":2,"mode":"service",
             "config":["STACKNUDGE_EXT_PROBE_WAIT"]}
            """.utf8)) else { return XCTFail("fixture manifest didn't parse") }
        let host = host()
        host.load(.init(installed: [probe, manifest("derby", mode: "view")]))
        spawner.last.ready()
        host.configChanged("probe", configValues: ["STACKNUDGE_EXT_PROBE_WAIT": "45",
                                                   "STACKNUDGE_SLACK_TOKEN": "secret"])
        XCTAssertEqual(spawner.spawned.count, 1)
        XCTAssertEqual(spawner.last.messages.last?["type"] as? String, "config")
        // Only its own declared keys, never the app's.
        XCTAssertEqual(spawner.last.messages.last?["values"] as? [String: String],
                       ["STACKNUDGE_EXT_PROBE_WAIT": "45"])

        host.configChanged("derby", configValues: [:])
        XCTAssertEqual(fetches, ["derby"])
    }

    // The whole path a fetched index takes: the recorded tier is re-checked
    // against it, and the reload that follows takes the signal away from an
    // extension that was saying "away", which puts it back to present.
    func testAnIndexDemotionTakesThePresenceSignalBackToNeutral() {
        tiers = ExtensionTiers.recording(.init(id: "away", name: "Away", version: "1",
                                               description: "", asset: "extension-away-1.tar.gz",
                                               sha256: "ab", requires: [], config: [],
                                               tier: "trusted"), in: [:])
        let signals = SignalRegistry()
        var values: [String] = []
        signals.onChange = { _, value in values.append(value) }
        let host = host(signals: signals)
        let away = manifest("away", capabilities: ["bluetooth", "signal:presence"])
        host.load(.init(installed: [away]))
        XCTAssertEqual(hello(spawner.last), ["bluetooth", "signal:presence"])
        spawner.last.ready()
        spawner.last.say(#"{"type":"signal","name":"presence","value":"away"}"#)
        XCTAssertEqual(signals.value(.presence), "away")

        // The next release's index no longer lists it.
        tiers = ExtensionTiers.reconciling(tiers, with: [])
        XCTAssertEqual(tiers, ["away": .view])
        host.load(.init(installed: [away]))
        XCTAssertEqual(signals.value(.presence), "present")
        XCTAssertEqual(values, ["away", "present"])
        XCTAssertEqual(spawner.last.types.last, "stop")
        XCTAssertEqual(host.refused.map(\.id), ["away"])
    }

    // Quitting tells every service to stop and waits, bounded, for them to go;
    // nothing starts again after, even if something reloads. The fakes never
    // exit on their own, so the wait here runs out its (short) timeout.
    // MARK: - Settings pages

    private func settingsOnly() -> ExtensionManifest {
        guard case .success(let m) = ExtensionManifest.parse(Data("""
            {"id":"away","name":"Away","version":"1","schema":2,"mode":"service",
             "surfaces":["settings"],"glance":true,
             "config":[{"key":"STACKNUDGE_EXT_AWAY_PHONE","type":"dynamic"},
                       {"key":"STACKNUDGE_EXT_AWAY_IDLE","type":"number","options":[10,30]}]}
            """.utf8)) else { fatalError("fixture manifest didn't parse") }
        return m
    }

    // No tab, so no ⌘N slot and no widget chip; it still runs.
    func testASettingsOnlyExtensionGetsNoTabOrGlance() {
        tiers = ["away": .service]
        var tabs: [[ExtensionTab]] = []
        let host = ExtensionHost(onTabsChanged: { tabs.append($0) },
                                 background: { $0() }, toMain: { $0() },
                                 tiers: { [unowned self] in self.tiers },
                                 makeSupervisor: { [unowned self] manifest, granted, onEvent in
                                     ServiceSupervisor.fake(id: manifest.id, granted: granted,
                                                            spawner: self.spawner, scheduler: self.clock,
                                                            onEvent: onEvent)
                                 })
        host.load(.init(installed: [settingsOnly(), manifest("derby", mode: "view")]))
        XCTAssertEqual(tabs.last?.map(\.id), ["derby"])
        XCTAssertEqual(host.manifests.map(\.id), ["away", "derby"])
        XCTAssertEqual(spawner.spawned("away").count, 1)

        spawner.last.ready()
        spawner.last.say(#"{"type":"document","document":{"schema":1,"header":{"title":"Away","badge":{"text":"Away","tone":"warning"}}}}"#)
        XCTAssertEqual(host.glances, [])
    }

    // Choices are kept for a declared dynamic key, and refused for anything
    // else: a fixed list, or a key it never declared.
    func testChoicesAreKeptOnlyForADeclaredDynamicKey() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [settingsOnly()]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"choices","key":"STACKNUDGE_EXT_AWAY_PHONE","options":[{"value":"Pixel","label":"Pixel · −70 dBm"}]}"#)
        spawner.last.say(#"{"type":"choices","key":"STACKNUDGE_EXT_AWAY_IDLE","options":[{"value":"5","label":"5 s"}]}"#)
        spawner.last.say(#"{"type":"choices","key":"STACKNUDGE_EXT_AWAY_OTHER","options":[{"value":"x","label":"x"}]}"#)
        XCTAssertEqual(host.choices, ["away": ["STACKNUDGE_EXT_AWAY_PHONE": [
            ConfigOption(value: "Pixel", label: "Pixel · −70 dBm"),
        ]]])

        // Dropped with the extension.
        host.load(.init(installed: []))
        XCTAssertEqual(host.choices, [:])
    }

    func testQuittingStopsEveryServiceAndStartsNothingAfter() {
        tiers = ["away": .service, "radar": .service]
        let host = host()
        host.load(.init(installed: [manifest("away"), manifest("radar")]))
        spawner.spawned.forEach { $0.ready() }
        let processes = spawner.spawned
        let began = Date()
        host.stopServices(waitingUpTo: 0.2)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
        XCTAssertTrue(processes.allSatisfy { $0.types.last == "stop" })
        processes.forEach { $0.exit(.exited(0)) }
        host.load(.init(installed: [manifest("away"), manifest("radar")]))
        XCTAssertEqual(spawner.spawned.count, 2)
        XCTAssertEqual(host.services, [:])
    }

    // MARK: - Sessions

    private func snapshot(_ pid: Int, _ state: SessionSnapshot.State) -> SessionSnapshot {
        SessionSnapshot(handle: "claude-\(pid)", pid: pid, agent: "claude", repo: "api", name: nil,
                        claudeSessionID: nil, state: state)
    }

    private func sessionEvents(_ process: FakeProcess) -> [[String: Any]] {
        process.messages.filter { $0["type"] as? String == "event" && $0["name"] as? String == "session" }
    }

    // A trusted service hears the whole list when it starts, then only what
    // changes. One without the grant hears nothing.
    func testSessionEventsGoOnlyToAServiceGrantedThem() {
        tiers = ["exchange": .trusted, "radar": .trusted]
        let host = host()
        host.updateSessions([snapshot(1, .idle), snapshot(2, .busy)])
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:session"]), manifest("radar")]))
        let exchange = spawner.spawned("exchange")[0]
        let radar = spawner.spawned("radar")[0]
        exchange.ready()
        radar.ready()
        XCTAssertEqual(sessionEvents(exchange).compactMap { $0["session"] as? String }, ["claude-1", "claude-2"])

        host.updateSessions([snapshot(1, .waiting), snapshot(2, .busy)])
        host.updateSessions([snapshot(1, .waiting)])
        XCTAssertEqual(sessionEvents(exchange).compactMap { $0["state"] as? String },
                       ["idle", "busy", "waiting", "ended"])
        XCTAssertTrue(sessionEvents(radar).isEmpty)
    }

    func testUsageReplayedOnStart() {
        tiers = ["exchange": .trusted, "radar": .trusted]
        let host = host()
        let window = UsageSnapshot(client: "claude", window: "short", label: "5h", used: 41, resetsAt: nil, hot: false)
        host.updateUsage([window])
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:usage"]), manifest("radar")]))
        let exchange = spawner.spawned("exchange")[0]
        let radar = spawner.spawned("radar")[0]
        exchange.ready()
        radar.ready()
        func usage(_ p: FakeProcess) -> [[String: Any]] {
            p.messages.filter { $0["type"] as? String == "event" && $0["name"] as? String == "usage" }
        }
        XCTAssertEqual(usage(exchange).compactMap { $0["id"] as? String }, ["claude.short"])
        host.updateUsage([])
        XCTAssertEqual(usage(exchange).compactMap { $0["state"] as? String }, ["gone"])
        XCTAssertTrue(usage(radar).isEmpty)
    }

    private func githubSnapshot(_ number: Int, ci: String? = "PENDING") -> GitHubSnapshot {
        GitHubSnapshot(url: "https://github.com/acme/app/pull/\(number)", repo: "acme/app", number: number,
                       title: "Add the companion", draft: false, review: nil, mergeable: "MERGEABLE", ci: ci,
                       threads: 0, threadsMore: false)
    }

    private func githubEvents(_ p: FakeProcess) -> [[String: Any]] {
        p.messages.filter { $0["type"] as? String == "event" && $0["name"] as? String == "github" }
    }

    func testReplaysGitHubOnStart() {
        tiers = ["exchange": .trusted, "radar": .trusted]
        let host = host()
        host.updateGitHub(on: true, [githubSnapshot(1)])
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:github"]), manifest("radar")]))
        let exchange = spawner.spawned("exchange")[0]
        let radar = spawner.spawned("radar")[0]
        exchange.ready()
        radar.ready()
        XCTAssertEqual(githubEvents(exchange).compactMap { $0["id"] as? String },
                       ["status", "https://github.com/acme/app/pull/1"])
        XCTAssertEqual(githubEvents(exchange).first?["state"] as? String, "on")
        XCTAssertTrue(githubEvents(radar).isEmpty)
    }

    func testStatusOnBeforeFirstPoll() {
        tiers = ["exchange": .trusted]
        let host = host()
        host.updateGitHub(on: true, [])
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:github"])]))
        spawner.last.ready()
        let sent = githubEvents(spawner.last)
        XCTAssertEqual(sent.compactMap { $0["id"] as? String }, ["status"])
        XCTAssertEqual(sent.first?["state"] as? String, "on")
    }

    func testServiceStartingWithEmptyOnList() {
        tiers = ["exchange": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:github"])]))
        spawner.last.ready()
        host.updateGitHub(on: true, [])
        let sent = githubEvents(spawner.last)
        XCTAssertEqual(sent.compactMap { $0["state"] as? String }, ["off", "on"])
        XCTAssertEqual(sent.compactMap { $0["id"] as? String }, ["status", "status"])
    }

    func testTurningActivityOffSendsOffAndGone() {
        tiers = ["exchange": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:github"])]))
        spawner.last.ready()
        host.updateGitHub(on: true, [githubSnapshot(1), githubSnapshot(2)])
        host.updateGitHub(on: false, [])
        let sent = githubEvents(spawner.last)
        XCTAssertEqual(sent.suffix(3).compactMap { $0["state"] as? String }, ["off", "gone", "gone"])
        XCTAssertEqual(sent.suffix(3).first?["id"] as? String, "status")
        XCTAssertTrue(host.githubSnapshots.isEmpty)
    }

    func testStatusSentOnlyOnChange() {
        tiers = ["exchange": .trusted]
        let host = host()
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:github"])]))
        spawner.last.ready()
        let before = githubEvents(spawner.last).count
        host.updateGitHub(on: false, [])
        XCTAssertEqual(githubEvents(spawner.last).count, before)
        host.updateGitHub(on: true, [])
        host.updateGitHub(on: true, [])
        let statuses = githubEvents(spawner.last).dropFirst(before).filter { $0["id"] as? String == "status" }
        XCTAssertEqual(statuses.count, 1)
        XCTAssertEqual(statuses.first?["state"] as? String, "on")
    }

    // A restarted process starts with the whole list again, and a session
    // that has already ended isn't in it.
    func testARestartedServiceHearsTheWholeListWithoutEndedSessions() {
        tiers = ["exchange": .trusted]
        let host = host()
        host.updateSessions([snapshot(1, .idle), snapshot(2, .ended)])
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:session"])]))
        spawner.last.ready()
        XCTAssertEqual(sessionEvents(spawner.last).compactMap { $0["session"] as? String }, ["claude-1"])
        spawner.last.exit(.exited(1))
        if case .restarting(let delay) = host.services["exchange"] { clock.advance(delay) }
        let second = spawner.last
        second.ready()
        XCTAssertEqual(sessionEvents(second).compactMap { $0["session"] as? String }, ["claude-1"])
    }

    // `event:session` is trusted: a service-tier extension asking for it
    // runs without it.
    func testSessionEventsNeedTheTrustedTier() {
        tiers = ["exchange": .service]
        let host = host()
        host.load(.init(installed: [manifest("exchange", capabilities: ["event:session"])]))
        spawner.last.ready()
        host.updateSessions([snapshot(1, .idle)])
        XCTAssertTrue(sessionEvents(spawner.last).isEmpty)
    }

    // MARK: - Actions setting

    private func commandHost(actionsOn: Bool) -> (ExtensionHost, () -> [String]) {
        tiers = ["keypad": .service]
        let host = host()
        var ran: [String] = []
        host.actionsEnabled = { actionsOn }
        host.onFocus = { ran.append("focus \($1)") }
        host.onOpenPanel = { ran.append("open \($1)") }
        host.load(.init(installed: [manifest("keypad", capabilities: ["session:focus", "panel:open"])]))
        spawner.last.ready()
        spawner.last.say(#"{"type":"focus","session":"claude-1"}"#)
        spawner.last.say(#"{"type":"open-panel","tab":"usage"}"#)
        return (host, { ran })
    }

    func testFocusAndOpenPanelAreRefusedAndLoggedWithTheSettingOff() {
        let (_, ran) = commandHost(actionsOn: false)
        XCTAssertEqual(ran(), [])
        XCTAssertTrue(logged.contains { $0.contains("focus refused") && $0.contains("extension actions are off") }, "\(logged)")
        XCTAssertTrue(logged.contains { $0.contains("open-panel refused") && $0.contains("extension actions are off") }, "\(logged)")
    }

    func testFocusAndOpenPanelRunWithTheSettingOn() {
        let (_, ran) = commandHost(actionsOn: true)
        XCTAssertEqual(ran(), ["focus claude-1", "open usage"])
        XCTAssertFalse(logged.contains { $0.contains("refused") }, "\(logged)")
    }

    func testTheActionsSettingIsReadLiveBetweenCommands() {
        tiers = ["keypad": .service]
        var on = false
        var ran: [String] = []
        let host = host()
        host.actionsEnabled = { on }
        host.onOpenPanel = { ran.append("open \($1)") }
        host.load(.init(installed: [manifest("keypad", capabilities: ["panel:open"])]))
        spawner.last.ready()
        let open = #"{"type":"open-panel","tab":"usage"}"#
        spawner.last.say(open)
        XCTAssertEqual(ran, [])
        on = true
        spawner.last.say(open)
        XCTAssertEqual(ran, ["open usage"])
        on = false
        spawner.last.say(open)
        XCTAssertEqual(ran, ["open usage"])
    }

    // MARK: - Feed

    // A feed event goes to the app with the extension's id and name, a
    // retract with its key, and an action on one goes back only while it runs.
    func testAFeedEventReachesTheAppAndItsActionComesBack() {
        tiers = ["exchange": .service]
        let host = host()
        var posted: [(String, String, ServiceProtocol.FeedPost)] = []
        var retracted: [(String, String)] = []
        host.onFeed = { posted.append(($0, $1, $2)) }
        host.onRetract = { retracted.append(($0, $1)) }
        host.load(.init(installed: [manifest("exchange", capabilities: ["feed"])]))
        XCTAssertFalse(host.performFeedAction(FeedAction(id: "send", label: "Send"), key: "draft-1", on: "exchange"),
                       "nothing is running to take it yet")
        spawner.last.ready()
        spawner.last.say(#"{"type":"feed","event":{"title":"Reply","key":"draft-1","action":{"id":"send","label":"Send"}}}"#)
        spawner.last.say(#"{"type":"retract","key":"draft-0"}"#)
        XCTAssertEqual(posted.map(\.0), ["exchange"])
        XCTAssertEqual(posted.first?.1, "exchange")
        XCTAssertEqual(posted.first?.2.action, FeedAction(id: "send", label: "Send"))
        XCTAssertEqual(retracted.map(\.1), ["draft-0"])

        XCTAssertTrue(host.performFeedAction(FeedAction(id: "send", label: "Send"), key: "draft-1", on: "exchange"))
        let sent = spawner.last.messages.filter { $0["type"] as? String == "action" }
        XCTAssertEqual(sent.first?["feed"] as? String, "draft-1")
    }

    // A Debug menu entry reaches a running service as an action line with no
    // row; one its manifest doesn't declare, or one sent before it runs, doesn't.
    func testADebugEntryReachesARunningServiceAsAnAction() {
        tiers = ["meetings": .service]
        let host = host()
        host.load(.init(installed: [manifest("meetings", debug: #"[{"id":"preview:start","label":"Starting now"}]"#),
                                    manifest("quiet")]))
        XCTAssertTrue(host.debugMenus.isEmpty, "a service that isn't running offers nothing")
        XCTAssertFalse(host.performDebug("preview:start", on: "meetings"))
        spawner.spawned("meetings").last?.ready()
        XCTAssertEqual(host.debugMenus.map(\.id), ["meetings"], "only extensions with entries")
        XCTAssertEqual(host.debugMenus.first?.entries.map(\.label), ["Starting now"])
        XCTAssertFalse(host.performDebug("rm-everything", on: "meetings"), "only declared entries")
        XCTAssertTrue(host.performDebug("preview:start", on: "meetings"))
        let sent = spawner.spawned("meetings").last?.messages.filter { $0["type"] as? String == "action" } ?? []
        XCTAssertEqual(sent.map { $0["id"] as? String }, ["preview:start"])
        XCTAssertNil(sent.first?["row"] as? String)
    }

    // The entries follow the process: once it crashes, or the extension is
    // removed, nothing is offered and nothing is sent.
    func testDebugEntriesLeaveWithTheServiceThatOfferedThem() {
        tiers = ["meetings": .service, "radar": .service]
        let host = host()
        let entries = #"[{"id":"preview:start","label":"Starting now"}]"#
        host.load(.init(installed: [manifest("meetings", debug: entries), manifest("radar", debug: entries)]))
        spawner.spawned("meetings").last?.ready()
        spawner.spawned("radar").last?.ready()
        XCTAssertEqual(host.debugMenus.map(\.id), ["meetings", "radar"])

        spawner.spawned("meetings").last?.exit(.exited(1))
        XCTAssertEqual(host.debugMenus.map(\.id), ["radar"])
        XCTAssertFalse(host.performDebug("preview:start", on: "meetings"))

        host.load(.init(installed: [manifest("meetings", debug: entries)]))
        XCTAssertFalse(host.debugMenus.map(\.id).contains("radar"))
        XCTAssertFalse(host.performDebug("preview:start", on: "radar"))
    }

    // Restarting, breaking or stopping takes the actions off its events, so
    // ⏎ never shows a label nothing will answer.
    func testAServiceThatGoesAwayLapsesItsFeedActions() {
        tiers = ["exchange": .service]
        let host = host()
        var lapsed: [String] = []
        host.onFeedActionsLapsed = { lapsed.append($0) }
        host.load(.init(installed: [manifest("exchange", capabilities: ["feed"])]))
        spawner.last.ready()
        spawner.last.exit(.exited(1))
        XCTAssertEqual(lapsed, ["exchange"])
        XCTAssertFalse(host.canPerformFeedAction(for: "exchange"))
        host.load(.init(installed: []))
        XCTAssertEqual(lapsed, ["exchange", "exchange"])
    }

    // MARK: - Tab keys

    // Actions only while running; ⌘R only once broken, as Retry.
    func testAServiceTabOffersActionsWhileRunningAndRetryOnceBroken() {
        XCTAssertEqual(ExtensionHost.tabKeys(mode: .view, state: nil), .view)
        XCTAssertEqual(ExtensionHost.tabKeys(mode: .service, state: .running),
                       .init(refresh: nil, actions: true))
        XCTAssertEqual(ExtensionHost.tabKeys(mode: .service, state: .starting),
                       .init(refresh: nil, actions: false))
        XCTAssertEqual(ExtensionHost.tabKeys(mode: .service, state: .restarting(after: 4)),
                       .init(refresh: nil, actions: false))
        XCTAssertEqual(ExtensionHost.tabKeys(mode: .service, state: .broken(.exited(1))),
                       .init(refresh: "Retry", actions: false))
    }

    // Retry on a broken service starts a new process with a clean slate: one
    // more crash restarts it rather than counting as the sixth.
    func testRetryingABrokenServiceStartsItAfreshWithANewCrashWindow() {
        tiers = ["away": .service]
        let host = host()
        host.load(.init(installed: [manifest("away")]))
        host.forceRefresh("away")
        XCTAssertEqual(spawner.spawned.count, 1, "⌘R does nothing on a running service")
        for _ in 0..<5 {
            spawner.last.exit(.exited(2))
            if case .restarting(let delay) = host.services["away"] { clock.advance(delay) }
        }
        XCTAssertEqual(host.services["away"], .broken(.exited(2)))
        XCTAssertEqual(host.tabKeys("away").refresh, "Retry")
        host.forceRefresh("away")
        XCTAssertEqual(spawner.spawned.count, 6)
        XCTAssertEqual(host.services["away"], .starting)
        XCTAssertNil(host.tabKeys("away").refresh)
        spawner.last.exit(.exited(2))
        XCTAssertEqual(host.services["away"], .restarting(after: 1))
    }

    // MARK: - Quitting, on real queues

    // Supervisors that run on their own queue, as in the app. Quitting must
    // keep each one alive until its stop has finished: released early, it
    // deinits and SIGKILLs its process instead of sending `stop`. Inline
    // hops, as every other test here uses, can't see that.
    func testQuittingAsksEachServiceToStopEvenWhenSupervisorsRunOnTheirOwnQueue() {
        tiers = ["away": .service, "radar": .service]
        spawner.exitOnStop = true
        let queue = DispatchQueue(label: "host-quit-test")
        let lock = NSLock()
        var mainHops = 0
        let host = ExtensionHost(
            background: { $0() },
            // Never run: main is what's blocked in the wait, and nothing the
            // stop needs may depend on it.
            toMain: { _ in lock.lock(); mainHops += 1; lock.unlock() },
            runner: { _, _, _ in .transient("stub") },
            tiers: { [unowned self] in self.tiers },
            makeSupervisor: { [spawner, clock] manifest, granted, onEvent in
                ServiceSupervisor(id: manifest.id, directory: "/extensions/\(manifest.id)",
                                  granted: granted, environment: [:],
                                  executable: { "/extensions/\(manifest.id)/run" },
                                  spawner: spawner, scheduler: clock,
                                  perform: { queue.async(execute: $0) }, onEvent: onEvent)
            })
        host.load(.init(installed: [manifest("away"), manifest("radar")]))
        queue.sync {}
        let processes = queue.sync { spawner.spawned }
        XCTAssertEqual(processes.count, 2)

        let began = Date()
        host.stopServices(waitingUpTo: 5)
        XCTAssertLessThan(Date().timeIntervalSince(began), 1, "a stop completion never came")
        queue.sync {}
        for process in processes {
            XCTAssertEqual(process.types, ["hello", "stop"])
            XCTAssertEqual(process.signals, [])
        }
        lock.lock(); XCTAssertGreaterThan(mainHops, 0); lock.unlock()
    }
}
