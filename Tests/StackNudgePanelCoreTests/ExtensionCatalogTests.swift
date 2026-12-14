import XCTest

@testable import StackNudgePanelCore

// The browser's state machine, driven with canned outcomes. Every side effect
// is injected, so an install can be made to fail without a network and the
// resulting pane state asserted directly.
@MainActor
final class ExtensionCatalogTests: XCTestCase {

    private func entry(_ id: String, version: String = "1.0.0")
        -> ExtensionInstaller.IndexEntry {
        .init(id: id, name: id.capitalized, version: version, description: "",
              asset: "\(id)-\(version).tar.gz", sha256: "abc", requires: [], config: [])
    }

    private func catalog(
        fetch: @escaping () -> Result<ExtensionInstaller.Catalogue, ExtensionInstaller.Failure>
            = { .success([]) },
        install: @escaping (ExtensionInstaller.IndexEntry) -> Result<String, ExtensionInstaller.Failure>
            = { .success($0.id) },
        remove: @escaping (String) -> Result<String, ExtensionInstaller.Failure>
            = { .success($0) },
        didChange: @escaping () -> Void = {}
    ) -> ExtensionCatalog {
        ExtensionCatalog(fetchCatalogue: fetch, performInstall: install, performRemove: remove,
                         background: { $0() }, toMain: { $0() }, didChange: didChange,
                         recordedTiers: { [:] }, recordedSources: { [:] })
    }

    // The completion must come back through the main hop. Every other test
    // injects `toMain: { $0() }`, so deleting the hop entirely left the suite
    // green — and in production that is @Published mutated from a global queue,
    // which SwiftUI does not forgive. This is the one test that observes the
    // hop rather than stubbing it away.
    func testEveryCompletionIsDeliveredThroughTheMainHop() {
        var hops = 0
        let c = ExtensionCatalog(fetchCatalogue: { .success([]) },
                                 performInstall: { .success($0.id) },
                                 performRemove: { .success($0) },
                                 background: { $0() },
                                 toMain: { hops += 1; $0() })
        c.install(entry("derby"))
        XCTAssertEqual(hops, 1, "install published without hopping to main")

        c.remove("derby")
        XCTAssertEqual(hops, 2, "remove published without hopping to main")

        c.reload()
        XCTAssertEqual(hops, 3, "reload published without hopping to main")
    }

    // MARK: - The background check

    // A catalogue whose fetches wait until the test runs them, so it can act
    // while one is in flight. `fetch` is read at the moment each one runs.
    private final class Deferred {
        var queued: [() -> Void] = []
        var fetch: () -> Result<ExtensionInstaller.Catalogue, ExtensionInstaller.Failure> = { .success([]) }
        var loads = 0
        func runAll() { while !queued.isEmpty { queued.removeFirst()() } }
    }

    private func deferredCatalog(_ d: Deferred) -> ExtensionCatalog {
        ExtensionCatalog(fetchCatalogue: { d.fetch() },
                         performInstall: { .success($0.id) }, performRemove: { .success($0) },
                         background: { d.queued.append($0) }, toMain: { $0() },
                         didLoadCatalogue: { d.loads += 1 },
                         recordedTiers: { [:] }, recordedSources: { [:] })
    }

    // Before anything has loaded there is nothing to keep quiet about, so the
    // first check is an ordinary load.
    func testTheFirstBackgroundCheckIsAPlainLoad() {
        let d = Deferred()
        d.fetch = { .success([self.entry("derby")]) }
        let c = deferredCatalog(d)
        c.refreshQuietly()
        XCTAssertEqual(c.load, .loading)
        d.runAll()
        XCTAssertEqual(c.load, .loaded)
        XCTAssertEqual(c.entries.map(\.version), ["1.0.0"])
    }

    // Once loaded, the check leaves the page as it is while it fetches and
    // lands a new version like any load: didLoadCatalogue is what rebuilds the
    // Settings rows that light the tab dot.
    func testABackgroundCheckKeepsThePageAndLandsANewVersion() {
        let d = Deferred()
        d.fetch = { .success([self.entry("derby")]) }
        let c = deferredCatalog(d)
        c.reload(); d.runAll()

        d.fetch = { .success([self.entry("derby", version: "1.1.0")]) }
        c.refreshQuietly()
        XCTAssertEqual(c.load, .loaded, "no loading state while it checks")
        XCTAssertTrue(c.refreshing)
        d.runAll()
        XCTAssertFalse(c.refreshing)
        XCTAssertEqual(c.entries.map(\.version), ["1.1.0"])
        XCTAssertEqual(d.loads, 2)
    }

    // A dropped connection on an hourly check shouldn't blank the browser or
    // the Settings rows. It only records that the source couldn't be read.
    func testAFailedBackgroundCheckKeepsTheLoadedCatalogue() {
        let d = Deferred()
        d.fetch = { .success([self.entry("derby")]) }
        let c = deferredCatalog(d)
        c.reload(); d.runAll()

        d.fetch = { .failure(.downloadFailed("offline")) }
        c.refreshQuietly(); d.runAll()
        XCTAssertEqual(c.load, .loaded)
        XCTAssertEqual(c.entries.map(\.id), ["derby"])
        let own = c.sourceSyncs[ExtensionCatalog.syncKey(ExtensionSource.builtIn.slug)]
        XCTAssertNotNil(own?.failure)
        XCTAssertNotNil(own?.synced, "still says when it last worked")
    }

    // Not while something is being installed or waits on its second ⏎.
    func testABackgroundCheckWaitsForAnInstallOrAConfirmation() {
        let d = Deferred()
        d.fetch = { .success([self.entry("derby")]) }
        let c = deferredCatalog(d)
        c.reload(); d.runAll()

        c.requestInstall(entry("derby"))
        XCTAssertEqual(c.confirming, "derby")
        c.refreshQuietly()
        XCTAssertTrue(d.queued.isEmpty, "skipped while a confirmation is pending")

        c.requestInstall(entry("derby"))
        XCTAssertTrue(c.isBusy("derby"))
        let install = d.queued.count
        c.refreshQuietly()
        XCTAssertEqual(d.queued.count, install, "skipped while the install runs")
    }

    // ⌘R during a background check isn't dropped: it runs once the check lands,
    // since the check may have read the setting before whatever asked changed it.
    func testAReloadDuringABackgroundCheckRunsAfterIt() {
        let d = Deferred()
        let c = deferredCatalog(d)
        c.reload(); d.runAll()

        c.refreshQuietly()
        c.reload()
        XCTAssertEqual(c.load, .loaded, "the reload waits")
        XCTAssertEqual(d.queued.count, 1)
        d.queued.removeFirst()()
        XCTAssertEqual(c.load, .loading, "then runs")
        d.runAll()
        XCTAssertEqual(c.load, .loaded)
        XCTAssertEqual(d.loads, 3)
    }

    // A ⏎ pressed while a check was fetching armed the version the page showed
    // then. If the check brings a different listing for it, the question no
    // longer describes what would install, so it is withdrawn.
    func testABackgroundCheckWithdrawsAConfirmationItChanged() {
        let d = Deferred()
        d.fetch = { .success([self.entry("derby"), self.entry("pulse")]) }
        let c = deferredCatalog(d)
        c.reload(); d.runAll()

        d.fetch = { .success([self.entry("derby", version: "1.1.0"), self.entry("pulse")]) }
        c.refreshQuietly()
        c.requestInstall(entry("derby"))
        d.runAll()
        XCTAssertNil(c.confirming)

        c.refreshQuietly()
        c.requestInstall(entry("pulse"))
        d.runAll()
        XCTAssertEqual(c.confirming, "pulse", "an unchanged listing keeps its question")
    }

    // MARK: - The merged row model

    private func manifest(_ id: String, version: String,
                          config: [ExtensionManifest.ConfigKey] = []) -> ExtensionManifest {
        ExtensionManifest(id: id, name: id.capitalized, version: version, schema: 1,
                          tab: .init(label: id), run: "./run",
                          requires: [], config: config, refresh: .never)
    }

    // The form configures the version that actually runs. Taking the index's
    // list instead would offer a field for a key a newer release added and this
    // install ignores.
    func testAnInstalledExtensionsOwnKeysWinOverTheIndexs() {
        var published = entry("derby", version: "2.0.0")
        published = .init(id: published.id, name: published.name, version: published.version,
                          description: published.description, asset: published.asset,
                          sha256: published.sha256, requires: published.requires,
                          config: ["STACKNUDGE_EXT_NEW"])
        let installed = manifest("derby", version: "1.0.0",
                                 config: [.init(key: "STACKNUDGE_EXT_OLD", label: nil,
                                                help: nil, placeholder: nil)])
        let rows = ExtensionCatalog.rows(catalogue: [published],
                                         installed: [installed], refused: [])
        XCTAssertEqual(rows[0].config.map(\.key), ["STACKNUDGE_EXT_OLD"])
    }

    // The index carries key names and no metadata, on purpose: it is a wire
    // format read by binaries of every version. An uninstalled row only shows
    // the "Reads …" line, and isConfigurable requires an install, so a
    // label-less key never reaches a form.
    func testAnUninstalledRowTakesItsKeyNamesFromTheIndex() {
        var published = entry("derby")
        published = .init(id: published.id, name: published.name, version: published.version,
                          description: published.description, asset: published.asset,
                          sha256: published.sha256, requires: published.requires,
                          config: ["STACKNUDGE_EXT_DERBY_ORG"])
        let rows = ExtensionCatalog.rows(catalogue: [published], installed: [], refused: [])
        XCTAssertEqual(rows[0].configKeyList, "STACKNUDGE_EXT_DERBY_ORG")
        XCTAssertFalse(rows[0].isConfigurable)
    }

    // The browser used to render the catalogue, the installed set and the
    // refusals as three independent lists.
    func testACatalogueEntryThatIsAlsoInstalledIsOneRow() {
        let rows = ExtensionCatalog.rows(catalogue: [entry("derby")],
                                         installed: [manifest("derby", version: "1.0.0")],
                                         refused: [])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].installedVersion, "1.0.0")
        XCTAssertEqual(rows[0].availableVersion, "1.0.0")
        XCTAssertFalse(rows[0].updateAvailable)
    }

    // The flagship refusal case: published, installed, and outgrown by a newer
    // publish. It used to show an orange "Remove" directly above a card
    // offering "Install".
    func testARefusedExtensionThatIsAlsoPublishedIsOneRow() {
        let rows = ExtensionCatalog.rows(
            catalogue: [entry("derby")], installed: [],
            refused: [.init(id: "derby", reason: "needs manifest schema 2")])
        XCTAssertEqual(rows.count, 1)
        XCTAssertNotNil(rows[0].refusedReason)
        XCTAssertTrue(rows[0].isInstalled, "a refusal is on disk, so it is removable")
    }

    // Installed but absent from the index — a hand-placed one, or one withdrawn
    // after publication. It appeared in no list at all while Settings counted it.
    func testAnInstalledExtensionMissingFromTheCatalogueIsStillListed() {
        let rows = ExtensionCatalog.rows(catalogue: [],
                                         installed: [manifest("local", version: "0.1")],
                                         refused: [])
        XCTAssertEqual(rows.map(\.id), ["local"])
        XCTAssertTrue(rows[0].isInstalled)
        XCTAssertNil(rows[0].availableVersion, "nothing to update to")
        XCTAssertFalse(rows[0].updateAvailable)
    }

    func testAnUpdateIsOfferedOnlyWhenBothVersionsAreKnownAndDiffer() {
        let rows = ExtensionCatalog.rows(catalogue: [entry("derby", version: "2.0.0")],
                                         installed: [manifest("derby", version: "1.0.0")],
                                         refused: [])
        XCTAssertTrue(rows[0].updateAvailable)
    }

    // Refusals first, then installed, then the rest — a refusal is what
    // somebody opened this page to understand.
    func testRowsAreOrderedRefusedThenInstalledThenAvailable() {
        let rows = ExtensionCatalog.rows(
            catalogue: [entry("available"), entry("installed"), entry("broken")],
            installed: [manifest("installed", version: "1.0.0")],
            refused: [.init(id: "broken", reason: "nope")])
        XCTAssertEqual(rows.map(\.id), ["broken", "installed", "available"])
    }

    func testTheSameIDFromEverySourceCollapsesToOneRow() {
        let rows = ExtensionCatalog.rows(
            catalogue: [entry("derby")],
            installed: [manifest("derby", version: "1.0.0")],
            refused: [.init(id: "derby", reason: "nope")])
        XCTAssertEqual(rows.count, 1)
    }

    // MARK: - Keyboard

    private var threeRows: [ExtensionRow] {
        ExtensionCatalog.rows(catalogue: [entry("available")],
                              installed: [manifest("installed", version: "1.0.0")],
                              refused: [.init(id: "broken", reason: "nope")])
    }

    // The chevron is drawn above the list and is a target like anything else, so
    // it is what ↓ reaches first from nothing and what ↑ stops against.
    func testArrowsWalkEveryTargetAndStopAtTheEnds() {
        let c = catalog()
        let rows = threeRows
        XCTAssertEqual(rows.map(\.id), ["broken", "installed", "available"])
        XCTAssertEqual(c.targets(among: rows),
                       [.back, .row("broken"), .row("installed"), .row("available")])

        c.moveSelection(among: rows, by: 1)
        XCTAssertEqual(c.selection, .back)
        c.moveSelection(among: rows, by: -1)
        XCTAssertEqual(c.selection, .back, "stops rather than wrapping")
        for _ in 0..<4 { c.moveSelection(among: rows, by: 1) }
        XCTAssertEqual(c.selectedID, "available", "and stops at the far end too")
    }

    func testUpFromNoSelectionTakesTheLastRow() {
        let c = catalog()
        c.moveSelection(among: threeRows, by: -1)
        XCTAssertEqual(c.selectedID, "available")
    }

    // Only while the fetch has failed, because that is the only time the button
    // is drawn. Offering a ring to a button nobody can see is the same defect as
    // drawing a button nothing can reach.
    func testTryAgainIsATargetOnlyWhileTheFetchHasFailed() {
        let loaded = catalog(fetch: { .success([]) })
        loaded.reload()
        XCTAssertEqual(loaded.targets(among: threeRows).contains(.retry), false)

        let failed = catalog(fetch: { .failure(.downloadFailed("x")) })
        failed.reload()
        XCTAssertEqual(failed.targets(among: threeRows)[1], .retry,
                       "drawn between the chevron and the rows, which is where it sits")
    }

    // A failed fetch does not hide what is installed, so the page still has rows
    // to seed onto; Try again is reached by walking up to it.
    func testAFailedFetchStillSeedsOntoARow() {
        let c = catalog(fetch: { .failure(.downloadFailed("x")) })
        c.reload()
        c.reconcileSelection(among: threeRows)
        XCTAssertEqual(c.selectedID, "broken")
    }

    // With nothing installed and nothing published there is no row to land on,
    // and Try again is the only thing on the page worth pressing.
    func testAFailedFetchWithNoRowsSeedsOntoTryAgain() {
        let c = catalog(fetch: { .failure(.downloadFailed("x")) })
        c.reload()
        c.reconcileSelection(among: [])
        XCTAssertEqual(c.selection, .retry)
    }

    // Enter does whatever the row's own button would: install an uninstalled
    // one, on the second press; the first arms it and says what it is.
    func testActivatingAnUninstalledRowInstallsIt() {
        var installed: [String] = []
        // Loaded, because activation resolves the row back to its index entry —
        // a row with nothing published behind it has nothing to install.
        let c = catalog(fetch: { .success([self.entry("available")]) },
                        install: { installed.append($0.id); return .success($0.id) })
        c.reload()
        c.selection = .row("available")
        c.activateSelection(among: threeRows)
        XCTAssertEqual(installed, [], "the first ⏎ only arms it")
        XCTAssertEqual(c.confirming, "available")
        c.activateSelection(among: threeRows)
        XCTAssertEqual(installed, ["available"])
    }

    // Enter never removes. Removal is on the extension's own page now, reached
    // from Settings → Extensions — Enter on a list where most rows install and
    // one deletes is a keystroke whose meaning depends on where the selection
    // happens to be, and the destructive end of that is the one you hit by
    // accident.
    func testActivatingAnInstalledRowDoesNotRemoveIt() {
        var removed: [String] = []
        let c = catalog(remove: { removed.append($0); return .success($0) })
        c.selection = .row("installed")
        c.activateSelection(among: threeRows)
        XCTAssertTrue(removed.isEmpty)
        XCTAssertNil(c.work["installed"])
    }

    // A refusal means the manifest did not parse, so the only key list
    // available is the catalogue's — and rendering fields from that writes
    // values into the config file for an extension that will never read them,
    // under labels its own manifest never agreed to.
    func testARefusedExtensionOffersNoConfigurableKeys() {
        let key = ExtensionManifest.ConfigKey(key: "STACKNUDGE_EXT_A", label: nil,
                                              help: nil, placeholder: nil)
        let refused = ExtensionRow(id: "broken", name: "broken", description: "",
                                   installedVersion: nil, availableVersion: "1.0.0",
                                   refusedReason: "needs manifest schema 2",
                                   requires: [], config: [key])
        XCTAssertTrue(refused.configurableKeys.isEmpty)
        XCTAssertFalse(refused.isConfigurable)
        // Still listed, and still removable — it is the thing somebody opened
        // this page to get rid of.
        XCTAssertTrue(refused.isInstalled)
    }

    // A failed row is showing a reason, so Enter clears it rather than
    // immediately retrying something the user has not read yet.
    func testActivatingAFailedRowDismissesTheFailureFirst() {
        var attempts = 0
        let c = catalog(fetch: { .success([self.entry("available")]) },
                        install: { _ in attempts += 1; return .failure(.installFailed("no")) })
        c.reload()
        c.selection = .row("available")
        c.activateSelection(among: threeRows)
        c.activateSelection(among: threeRows)
        XCTAssertEqual(attempts, 1)
        XCTAssertNotNil(c.failure(for: "available"))

        c.activateSelection(among: threeRows)
        XCTAssertEqual(attempts, 1, "the second press dismissed rather than retried")
        XCTAssertNil(c.failure(for: "available"))
    }

    func testActivatingWithNothingSelectedDoesNothing() {
        var installed: [String] = []
        let c = catalog(install: { installed.append($0.id); return .success($0.id) })
        c.activateSelection(among: threeRows)
        XCTAssertTrue(installed.isEmpty)
    }

    // A selection pointing at a row that has gone would highlight nothing and
    // make Enter a no-op.
    func testTheSelectionMovesToTheFirstRowWhenItsOwnRowDisappears() {
        let c = catalog()
        c.selection = .row("installed")
        c.reconcileSelection(among: threeRows)
        XCTAssertEqual(c.selectedID, "installed")

        c.reconcileSelection(among: threeRows.filter { $0.id != "installed" })
        XCTAssertEqual(c.selectedID, "broken", "lands somewhere rather than nowhere")
    }

    // The row is gone, so the selection falls back to what the page still draws.
    // Nothing is not an option: it leaves ⏎ advertised against no target.
    func testWithNoRowsTheSelectionFallsBackToTheChevron() {
        let c = catalog()
        c.selection = .row("installed")
        c.reconcileSelection(among: [])
        XCTAssertEqual(c.selection, .back)
        XCTAssertNil(c.selectedID)
    }

    // The page used to open with nothing selected, so Return did nothing while
    // the footer advertised it. The catalogue arrives after the view does, so
    // seeding has to survive the rows changing under it.
    func testArrivingSelectsTheFirstRow() {
        let c = catalog()
        XCTAssertNil(c.selectedID)
        c.reconcileSelection(among: threeRows)
        XCTAssertEqual(c.selectedID, "broken")
    }

    // Row order is what makes seeding safe to do unprompted: refusals sort
    // first, then what is installed, and only then what is merely published, so
    // Return lands on a page rather than on an install nobody asked for.
    func testTheSeededRowIsNeverAnInstallWhenAnythingIsInstalled() {
        let c = catalog()
        c.reconcileSelection(among: threeRows)
        let seeded = threeRows.first { $0.id == c.selectedID }
        XCTAssertEqual(seeded?.isInstalled, true)
    }

    func testCommandArrowsJumpToTheFirstAndLastTarget() {
        let c = catalog()
        c.selectEdge(among: threeRows, top: false)
        XCTAssertEqual(c.selectedID, "available")
        c.selectEdge(among: threeRows, top: true)
        XCTAssertEqual(c.selection, .back)
    }

    // An empty catalogue still has its chevron, so ⌘↑↓ land somewhere rather
    // than leaving the page with no ring at all.
    func testJumpingWithNoRowsLandsOnTheChevron() {
        let c = catalog()
        c.selectEdge(among: [], top: true)
        XCTAssertEqual(c.selection, .back)
        XCTAssertNil(c.selectedID)
    }

    // MARK: - Loading

    func testLoadingPublishesTheEntries() {
        let c = catalog(fetch: { .success([self.entry("derby"), self.entry("radar")]) })
        c.reload()
        XCTAssertEqual(c.load, .loaded)
        XCTAssertEqual(c.entries.map(\.id), ["derby", "radar"])
    }

    // A release published before extensions existed has no index at all, which
    // is an empty catalogue rather than something being wrong.
    func testAnEmptyCatalogueIsLoadedNotFailed() {
        let c = catalog(fetch: { .success([]) })
        c.reload()
        XCTAssertEqual(c.load, .loaded)
        XCTAssertTrue(c.entries.isEmpty)
    }

    func testAFailedLoadKeepsTheReason() {
        let c = catalog(fetch: { .failure(.downloadFailed("the release list")) })
        c.reload()
        guard case .failed(let why) = c.load else { return XCTFail("expected a failure") }
        XCTAssertTrue(why.contains("couldn't download"), why)
    }

    // loadIfNeeded is what onAppear calls, so it must not re-fetch every time
    // the pane is opened — but it must retry after a failure, or the only way
    // back is to quit.
    func testLoadIfNeededFetchesOnceButRetriesAfterAFailure() {
        var calls = 0
        let c = catalog(fetch: {
            calls += 1
            return calls == 1 ? .failure(.downloadFailed("x")) : .success([])
        })
        c.loadIfNeeded()
        XCTAssertEqual(calls, 1)
        c.loadIfNeeded()
        XCTAssertEqual(calls, 2, "a failed load must be retryable")
        c.loadIfNeeded()
        XCTAssertEqual(calls, 2, "a loaded catalogue must not re-fetch")
    }

    // MARK: - Installing

    // Re-discovery is what republishes the tab strip, so a tab appears without
    // the user restarting.
    func testASuccessfulInstallTriggersRediscovery() {
        var rediscovered = 0
        let c = catalog(didChange: { rediscovered += 1 })
        c.install(entry("derby"))
        XCTAssertNil(c.work["derby"])
        XCTAssertEqual(rediscovered, 1)
    }

    func testAFailedInstallKeepsItsReasonAgainstThatExtension() {
        let c = catalog(install: { _ in .failure(.checksumMismatch(expected: "a", actual: "b")) })
        c.install(entry("derby"))
        guard case .failed(let why) = c.work["derby"] else { return XCTFail("expected a failure") }
        XCTAssertTrue(why.contains("checksum"), why)
    }

    // One failing install must not make the others look broken.
    func testAFailureIsPerExtension() {
        let c = catalog(install: { $0.id == "derby" ? .failure(.installFailed("no")) : .success($0.id) })
        c.install(entry("derby"))
        c.install(entry("radar"))
        XCTAssertNotNil(c.work["derby"])
        XCTAssertNil(c.work["radar"])
    }

    func testAFailureCanBeDismissed() {
        let c = catalog(install: { _ in .failure(.installFailed("no")) })
        c.install(entry("derby"))
        c.dismissFailure(for: "derby")
        XCTAssertNil(c.work["derby"])
    }

    // Dismissing is for a failure, not for an install still running — otherwise
    // a click would hide a spinner that is still doing something.
    func testDismissingDoesNotClearWorkInFlight() {
        var release: (() -> Void)?
        let c = ExtensionCatalog(fetchCatalogue: { .success([]) },
                                 performInstall: { _ in .success("derby") },
                                 performRemove: { .success($0) },
                                 background: { work in release = work },
                                 toMain: { $0() })
        c.install(entry("derby"))
        XCTAssertEqual(c.work["derby"], .installing)
        c.dismissFailure(for: "derby")
        XCTAssertEqual(c.work["derby"], .installing)
        release?()
    }

    // A second press while one is in flight would race to publish.
    //
    // The previous version of this test asserted nothing: it used
    // `background: { _ in }`, so the runner never executed and `calls == 0`
    // held whether or not the gate existed. The deferred shape below — capture
    // the work, assert, then release it — is what actually observes it, and is
    // the same pattern the dismiss test already used.
    func testASecondInstallWhileOneIsRunningIsIgnored() {
        var calls = 0
        var pending: [() -> Void] = []
        let c = ExtensionCatalog(fetchCatalogue: { .success([]) },
                                 performInstall: { _ in calls += 1; return .success("derby") },
                                 performRemove: { .success($0) },
                                 background: { pending.append($0) },
                                 toMain: { $0() })
        c.install(entry("derby"))
        c.install(entry("derby"))
        XCTAssertEqual(pending.count, 1, "the second press must not dispatch")

        pending.forEach { $0() }
        XCTAssertEqual(calls, 1)
    }

    func testASecondRemoveWhileOneIsRunningIsIgnored() {
        var calls = 0
        var pending: [() -> Void] = []
        let c = ExtensionCatalog(fetchCatalogue: { .success([]) },
                                 performInstall: { .success($0.id) },
                                 performRemove: { _ in calls += 1; return .success("derby") },
                                 background: { pending.append($0) },
                                 toMain: { $0() })
        c.remove("derby")
        c.remove("derby")
        XCTAssertEqual(pending.count, 1)
        pending.forEach { $0() }
        XCTAssertEqual(calls, 1)
    }

    // Retrying after a failure has to actually start something. The buttons
    // render enabled in the failed state, so a gate on "has ever failed" made
    // the obvious response to an error a silent no-op.
    func testInstallCanBeRetriedAfterAFailure() {
        var attempts = 0
        let c = catalog(install: { entry in
            attempts += 1
            return attempts == 1 ? .failure(.installFailed("no")) : .success(entry.id)
        })
        c.install(entry("derby"))
        XCTAssertNotNil(c.failure(for: "derby"))

        c.install(entry("derby"))
        XCTAssertEqual(attempts, 2, "a failed row must be retryable without dismissing first")
        XCTAssertNil(c.failure(for: "derby"))
    }

    func testRemoveCanBeRetriedAfterAFailure() {
        var attempts = 0
        let c = catalog(remove: { id in
            attempts += 1
            return attempts == 1 ? .failure(.installFailed("no")) : .success(id)
        })
        c.remove("derby")
        c.remove("derby")
        XCTAssertEqual(attempts, 2)
    }

    // A failed row is idle, not in flight — it is showing a reason, not doing
    // anything, so it must not render a spinner.
    func testAFailedRowIsNotBusy() {
        let c = catalog(install: { _ in .failure(.installFailed("no")) })
        c.install(entry("derby"))
        XCTAssertFalse(c.isBusy("derby"))
        XCTAssertNotNil(c.failure(for: "derby"))
    }

    // Reload is what both the R key and "Try again" call, and each ungated call
    // blocks a pool thread inside the fetch.
    func testReloadIsGatedWhileOneIsInFlight() {
        var calls = 0
        var pending: [() -> Void] = []
        let c = ExtensionCatalog(fetchCatalogue: { calls += 1; return .success([]) },
                                 performInstall: { .success($0.id) },
                                 performRemove: { .success($0) },
                                 background: { pending.append($0) },
                                 toMain: { $0() })
        c.reload()
        c.reload()
        c.reload()
        XCTAssertEqual(pending.count, 1, "three presses, one fetch")
        pending.forEach { $0() }
        XCTAssertEqual(calls, 1)

        c.reload()
        XCTAssertEqual(pending.count, 2, "gated while in flight, not forever")
    }

    // The published state has to be set before the work is dispatched, or a
    // synchronous runner would clear it and leave the row looking idle.
    func testTheRowIsMarkedBusyBeforeTheWorkIsDispatched() {
        var observed: Bool?
        let c = ExtensionCatalog(fetchCatalogue: { .success([]) },
                                 performInstall: { .success($0.id) },
                                 performRemove: { .success($0) },
                                 background: { _ in },
                                 toMain: { $0() })
        c.install(entry("derby"))
        observed = c.isBusy("derby")
        XCTAssertEqual(observed, true)
    }

    // MARK: - Removing    // MARK: - Removing

    func testRemovingAlsoTriggersRediscovery() {
        var rediscovered = 0
        let c = catalog(didChange: { rediscovered += 1 })
        c.remove("derby")
        XCTAssertNil(c.work["derby"])
        XCTAssertEqual(rediscovered, 1)
    }

    func testAFailedRemovalKeepsItsReason() {
        let c = catalog(remove: { _ in .failure(.installFailed("permission denied")) })
        c.remove("derby")
        guard case .failed = c.work["derby"] else { return XCTFail("expected a failure") }
    }

    // MARK: - The rows Settings lists

    // The merge the Settings list is built from, including *which* catalogue it
    // uses — which is the part that was wrong. The controller passed an empty
    // one, so every installed row came back with no availableVersion, nothing
    // was ever an update, and the count was permanently zero while tests over
    // hand-built rows passed.
    func testSettingsRowsCompareAgainstTheLoadedCatalogue() {
        let c = catalog(fetch: { .success([self.entry("derby", version: "1.1.0")]) })
        let installed = manifest("derby", version: "1.0.0")

        // Before the catalogue lands there is nothing to compare against, and
        // the row must not claim an update it cannot name.
        let cold = c.settingsRows(installed: [installed], refused: [])
        XCTAssertFalse(cold[0].updateAvailable)
        XCTAssertNil(cold[0].availableVersion)

        c.reload()
        let warm = c.settingsRows(installed: [installed], refused: [])
        XCTAssertEqual(warm[0].availableVersion, "1.1.0")
        XCTAssertTrue(warm[0].updateAvailable)
        XCTAssertEqual(warm.filter(\.updateAvailable).count, 1)
    }

    // A loaded catalogue listing the installed version is not an update.
    func testAnExtensionAtTheLatestVersionIsNotAnUpdate() {
        let c = catalog(fetch: { .success([self.entry("derby", version: "1.0.0")]) })
        c.reload()
        let rows = c.settingsRows(installed: [manifest("derby", version: "1.0.0")], refused: [])
        XCTAssertFalse(rows[0].updateAvailable)
    }

    // Whoever merged the two lists needs telling when a catalogue lands, or the
    // Settings list keeps whatever it was built from before the fetch.
    // Every install asks first, whatever its tier; the same ⏎ again installs
    // it, and moving off the row withdraws the question.
    func testEveryInstallTakesTwoDeliberateSteps() {
        var installed: [String] = []
        var trusted = entry("away")
        trusted.tier = "trusted"
        let c = ExtensionCatalog(fetchCatalogue: { .success([trusted, self.entry("derby")]) },
                                 performInstall: { installed.append($0.id); return .success($0.id) },
                                 background: { $0() }, toMain: { $0() },
                                 recordedTiers: { [:] })
        c.reload()
        let rows = ExtensionCatalog.rows(catalogue: c.entries, installed: [], refused: [])
        c.selection = .row("away")
        c.activateSelection(among: rows)
        XCTAssertEqual(c.confirming, "away")
        XCTAssertTrue(installed.isEmpty)
        c.selection = .row("derby")
        XCTAssertNil(c.confirming, "moving off withdraws it")
        c.activateSelection(among: rows)
        XCTAssertTrue(installed.isEmpty, "a view-tier one asks too")
        XCTAssertEqual(c.confirmationText(for: c.entries[1], updating: false), "\u{23CE} again to install 1.0.0.")
        c.activateSelection(among: rows)
        XCTAssertEqual(installed, ["derby"])
        c.selection = .row("away")
        c.activateSelection(among: rows)
        c.activateSelection(among: rows)
        XCTAssertEqual(installed, ["derby", "away"])
        XCTAssertFalse(ExtensionCatalog.confirmationText(for: trusted).contains("STACKNUDGE"))
    }

    // An update asks too, from every entry point: the browser's ⏎
    // (activateSelection) and the card's and the page's Update
    // (requestInstall, which both call). It says what the extension asks for
    // only when the tier rises above what's recorded.
    func testEveryUpdateAsksAndSaysMoreWhenItRaisesTheTier() {
        var installed: [String] = []
        var away = entry("away", version: "2.0.0")
        away.tier = "trusted"
        away.mode = "service"
        away.capabilities = ["bluetooth"]
        var recorded: [String: ExtensionTier] = ["away": .trusted]
        let c = ExtensionCatalog(fetchCatalogue: { .success([away]) },
                                 performInstall: { installed.append($0.id); return .success($0.id) },
                                 background: { $0() }, toMain: { $0() },
                                 recordedTiers: { recorded })
        c.reload()
        let manifest: ExtensionManifest = {
            guard case .success(let m) = ExtensionManifest.parse(Data(#"{"id":"away","name":"Away","version":"1.0.0","schema":1}"#.utf8))
            else { fatalError() }
            return m
        }()
        let rows = ExtensionCatalog.rows(catalogue: c.entries, installed: [manifest], refused: [])
        XCTAssertTrue(rows[0].updateAvailable)

        // Same tier: a short line, and two steps, by ⏎ and by the button.
        c.selection = .row("away")
        c.activateSelection(among: rows)
        XCTAssertEqual(installed, [])
        XCTAssertEqual(c.confirmationText(for: away, updating: true), "\u{23CE} again to update to 2.0.0.")
        c.requestInstall(away)
        XCTAssertEqual(installed, ["away"])

        // Raising it from service: the fuller line.
        recorded = ["away": .service]
        XCTAssertEqual(c.confirmationText(for: away, updating: true),
                       "Runs in the background. Asks for: Bluetooth. \u{23CE} again to update to 2.0.0.")
        c.activateSelection(among: rows)
        XCTAssertEqual(c.confirming, "away")
        c.requestInstall(away)
        XCTAssertEqual(installed.count, 2, "the second request confirms")

        XCTAssertFalse(ExtensionCatalog.needsConfirmation(away, recorded: .trusted))
        XCTAssertTrue(ExtensionCatalog.needsConfirmation(away, recorded: nil))
        XCTAssertFalse(ExtensionCatalog.needsConfirmation(entry("derby"), recorded: nil))
    }

    // Opening Browse arms nothing: the seeded row is often installable (the
    // ranking puts updates and what isn't installed first), and the ⏎ that
    // opened the page mustn't count as the first of two.
    func testOpeningBrowseArmsNothingEvenOnAnInstallableRow() {
        var installed: [String] = []
        let c = ExtensionCatalog(fetchCatalogue: { .success([self.entry("zeta"), self.entry("alpha")]) },
                                 performInstall: { installed.append($0.id); return .success($0.id) },
                                 background: { $0() }, toMain: { $0() }, recordedTiers: { [:] })
        c.reload()
        let shown = ExtensionCatalog.browseRows(ExtensionCatalog.rows(catalogue: c.entries, installed: [],
                                                                      refused: []), query: "").shown
        c.reconcileSelection(among: shown)
        XCTAssertEqual(c.selection, .row("alpha"), "seeded on the first ranked row, an install")
        XCTAssertNil(c.confirming)
        c.activateSelection(among: shown)
        XCTAssertTrue(installed.isEmpty, "one ⏎ in Browse never installs")
    }

    // A row this Mac can't install yet does nothing on ⏎.
    func testANeedsRowDoesNotInstall() {
        var installed: [String] = []
        var needy = entry("derby")
        needy = .init(id: "derby", name: "Derby", version: "1.0.0", description: "", asset: needy.asset,
                      sha256: "abc", requires: ["python3"], config: [])
        let c = ExtensionCatalog(fetchCatalogue: { .success([needy]) },
                                 performInstall: { installed.append($0.id); return .success($0.id) },
                                 background: { $0() }, toMain: { $0() },
                                 probeRequirement: { _ in .missing }, recordedTiers: { [:] })
        c.reload()
        let rows = ExtensionCatalog.rows(catalogue: c.entries, installed: [], refused: [])
        c.selection = .row("derby")
        c.activateSelection(among: rows)
        c.activateSelection(among: rows)
        XCTAssertTrue(installed.isEmpty)
        XCTAssertNil(c.confirming)
    }

    // A pending question goes with leaving, reloading, or the list changing.
    func testAPendingConfirmationIsDroppedOnReloadAndReconcile() {
        var away = entry("away")
        away.tier = "service"
        let c = ExtensionCatalog(fetchCatalogue: { .success([away]) },
                                 background: { $0() }, toMain: { $0() }, recordedTiers: { [:] })
        c.reload()
        let rows = ExtensionCatalog.rows(catalogue: c.entries, installed: [], refused: [])
        c.selection = .row("away")
        c.activateSelection(among: rows)
        XCTAssertEqual(c.confirming, "away")
        c.reload()
        XCTAssertNil(c.confirming)
        c.activateSelection(among: rows)
        c.reconcileSelection(among: rows)
        XCTAssertNil(c.confirming)
        c.activateSelection(among: rows)
        c.cancelConfirmation()
        XCTAssertNil(c.confirming)
    }

    private func tiered(_ tier: String?, capabilities: [String]?, mode: String? = "service")
        -> ExtensionInstaller.IndexEntry {
        var e = entry("radar")
        e.tier = tier
        e.capabilities = capabilities
        e.mode = mode
        return e
    }

    // It says what this extension asks for, in plain words, and nothing else:
    // Radar asking for nothing special must not be said to use Bluetooth.
    func testTheConfirmationListsWhatThatExtensionAsksFor() {
        let again = "\u{23CE} again to install 1.0.0."
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("trusted",
                                                                     capabilities: ["bluetooth", "signal:presence"])),
                       "Runs in the background. Asks for: Bluetooth, locking the Mac when you're away. " + again)
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("trusted", capabilities: [])),
                       "Runs in the background. " + again)
        // Only what the tier would grant: a service-tier entry asking for
        // Bluetooth won't get it, so it isn't promised.
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("service",
                                                                     capabilities: ["bluetooth", "event:idle"])),
                       "Runs in the background. Asks for: knowing how long the Mac has been idle. " + again)
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("trusted", capabilities: ["calendar"])),
                       "Runs in the background. Asks for: reading your calendar. " + again)
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("service", capabilities: ["calendar"])),
                       "Runs in the background. " + again)
        // A view extension is granted nothing and doesn't run in the background.
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("trusted", capabilities: ["bluetooth"],
                                                                     mode: "view")), again)
        // An old index, with no capabilities or mode: neutral.
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered("trusted", capabilities: nil, mode: nil),
                                                         updating: true),
                       "Runs in the background with more access than a tab. \u{23CE} again to update to 1.0.0.")
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: tiered(nil, capabilities: ["bluetooth"])), again)
        let unknown = tiered("trusted", capabilities: ["teleport", "feed"])
        XCTAssertEqual(ExtensionCatalog.confirmationText(for: unknown),
                       "Runs in the background. Asks for: posting to the event feed. " + again)
    }

    private func installedManifest(_ id: String, version: String = "1.0.0",
                                   description: String = "") -> ExtensionManifest {
        guard case .success(let m) = ExtensionManifest.parse(Data("""
            {"id":"\(id)","name":"\(id.capitalized)","version":"\(version)","schema":1,
             "description":"\(description)"}
            """.utf8)) else { fatalError("fixture manifest didn't parse") }
        return m
    }

    // Settings lists what's installed; the catalogue is the browser's.
    func testSettingsListsInstalledAndRefusedOnly() {
        let c = ExtensionCatalog(fetchCatalogue: { .success([self.entry("derby"), self.entry("pylon"),
                                                              self.entry("system")]) },
                                 background: { $0() }, toMain: { $0() })
        c.reload()
        let rows = c.settingsRows(installed: [installedManifest("away")],
                                  refused: [.init(id: "broken", reason: "needs schema 9")])
        XCTAssertEqual(rows.map(\.id).sorted(), ["away", "broken"])
    }

    // An installed extension describes itself from its manifest on disk, so
    // one the index doesn't list (or lists differently) still has its line.
    func testAnInstalledExtensionsDescriptionComesFromItsManifest() {
        let away = installedManifest("away", description: "Locks the Mac when your phone leaves")
        XCTAssertEqual(ExtensionCatalog.rows(catalogue: [], installed: [away], refused: []).first?.description,
                       "Locks the Mac when your phone leaves")
        var published = entry("away")
        published = .init(id: "away", name: "Away", version: "1.0.0", description: "Index text",
                          asset: published.asset, sha256: "abc", requires: [], config: [])
        XCTAssertEqual(ExtensionCatalog.rows(catalogue: [published], installed: [away], refused: [])
                        .first?.description, "Locks the Mac when your phone leaves")
        XCTAssertEqual(ExtensionCatalog.rows(catalogue: [published], installed: [installedManifest("away")],
                                             refused: []).first?.description,
                       "Index text", "an empty manifest description falls back to the index")
        XCTAssertEqual(ExtensionCatalog.rows(catalogue: [published], installed: [], refused: [])
                        .first?.description, "Index text")
    }

    // The browser: updates first, then not installed, then installed, ten at
    // most until you search; a search shows every match.
    func testTheBrowserRanksCapsAndSearches() {
        let entries = (1...14).map { entry(String(format: "ext%02d", $0)) }
            + [entry("derby", version: "2.0.0")]
        let rows = ExtensionCatalog.rows(catalogue: entries,
                                         installed: [installedManifest("ext03"), installedManifest("derby")],
                                         refused: [])
        let browse = ExtensionCatalog.browseRows(rows, query: "")
        XCTAssertEqual(browse.shown.count, 10)
        XCTAssertEqual(browse.more, 5)
        XCTAssertEqual(browse.shown.first?.id, "derby", "the update comes first")
        XCTAssertFalse(browse.shown.contains { $0.id == "ext03" }, "installed come last, past the cap")
        XCTAssertEqual(browse.shown[1].id, "ext01")

        let found = ExtensionCatalog.browseRows(rows, query: "EXT1")
        XCTAssertEqual(found.shown.map(\.id), ["ext10", "ext11", "ext12", "ext13", "ext14"])
        XCTAssertEqual(found.more, 0)
        XCTAssertTrue(ExtensionCatalog.browseRows(rows, query: "nothing like it").shown.isEmpty)
    }

    func testSearchMatchesNameAndDescriptionIgnoringCaseAndDiacritics() {
        let rows = [ExtensionRow(id: "a", name: "Café Radar", description: "", installedVersion: nil,
                                 availableVersion: "1", refusedReason: nil, requires: [], config: []),
                    ExtensionRow(id: "b", name: "Other", description: "Locks the MAC", installedVersion: nil,
                                 availableVersion: "1", refusedReason: nil, requires: [], config: [])]
        XCTAssertEqual(ExtensionCatalog.matching(rows, query: "cafe").map(\.id), ["a"])
        XCTAssertEqual(ExtensionCatalog.matching(rows, query: "mac").map(\.id), ["b"])
    }

    // "Needs X" only for what this Mac lacks, probed once per name.
    func testOnlyMissingRequirementsAreReported() {
        var probed: [String] = []
        var a = entry("derby"), b = entry("away"), c0 = entry("system")
        a = .init(id: a.id, name: a.name, version: a.version, description: "", asset: a.asset,
                  sha256: "abc", requires: ["python3"], config: [])
        b = .init(id: b.id, name: b.name, version: b.version, description: "", asset: b.asset,
                  sha256: "abc", requires: ["swiftc", "python3"], config: [])
        let entries = [a, b, c0]
        let c = ExtensionCatalog(fetchCatalogue: { .success(.init(entries: entries)) },
                                 background: { $0() }, toMain: { $0() },
                                 probeRequirement: { probed.append($0); return $0 == "python3" ? .works : .missing })
        c.reload()
        XCTAssertEqual(Set(probed), ["python3", "swiftc"])
        XCTAssertEqual(probed.count, 2)
        XCTAssertEqual(c.unmetRequirements, ["away": [.init(name: "swiftc", check: .missing)]])
    }

    // One that is there but won't run blocks the install just the same, and
    // stays told apart from one that is absent.
    func testARequirementThatWontRunBlocksTheInstall() {
        var installed: [String] = []
        var needy = entry("derby")
        needy = .init(id: "derby", name: "Derby", version: "1.0.0", description: "", asset: needy.asset,
                      sha256: "abc", requires: ["python3"], config: [])
        let c = ExtensionCatalog(fetchCatalogue: { .success([needy]) },
                                 performInstall: { installed.append($0.id); return .success($0.id) },
                                 background: { $0() }, toMain: { $0() },
                                 probeRequirement: { _ in .wontRun(path: "/usr/bin/python3") },
                                 recordedTiers: { [:] })
        c.reload()
        let rows = ExtensionCatalog.rows(catalogue: c.entries, installed: [], refused: [])
        c.selection = .row("derby")

        c.activateSelection(among: rows)
        c.activateSelection(among: rows)

        XCTAssertEqual(c.unmetRequirements,
                       ["derby": [.init(name: "python3", check: .wontRun(path: "/usr/bin/python3"))]])
        XCTAssertEqual(installed, [])
    }

    func testTheCardSaysWhatIsMissingAndWhatWontRun() {
        let missing = ExtensionInstaller.UnmetRequirement(name: "swiftc", check: .missing)
        let alsoMissing = ExtensionInstaller.UnmetRequirement(name: "ruby", check: .missing)
        let broken = ExtensionInstaller.UnmetRequirement(name: "python3",
                                                         check: .wontRun(path: "/usr/bin/python3"))

        XCTAssertEqual(ExtensionCatalog.unmetText([missing, alsoMissing]), "Needs swiftc, ruby")
        XCTAssertEqual(ExtensionCatalog.unmetText([broken]), "/usr/bin/python3 won't run")
        XCTAssertEqual(ExtensionCatalog.unmetText([missing, broken]),
                       "Needs swiftc \u{00B7} /usr/bin/python3 won't run")
    }

    func testLoadingTheCatalogueReportsThatItChanged() {
        var rebuilds = 0
        let c = ExtensionCatalog(fetchCatalogue: { .success([self.entry("derby")]) },
                                 performInstall: { .success($0.id) },
                                 performRemove: { .success($0) },
                                 background: { $0() }, toMain: { $0() },
                                 didLoadCatalogue: { rebuilds += 1 })
        c.reload()
        XCTAssertEqual(rebuilds, 1)
    }

    // MARK: - Search

    private func row(_ id: String, name: String, description: String = "",
                     installed: Bool = false,
                     config: [ExtensionManifest.ConfigKey] = []) -> ExtensionRow {
        ExtensionRow(id: id, name: name, description: description,
                     installedVersion: installed ? "1.0.0" : nil,
                     availableVersion: "1.0.0", refusedReason: nil,
                     requires: [], config: config)
    }

    private var sample: [ExtensionRow] {
        [row("derby", name: "Token Derby", description: "A horse race."),
         row("system", name: "System", description: "CPU, memory and disk.")]
    }

    func testAnEmptyQueryFiltersNothing() {
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "").count, 2)
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "   ").count, 2)
    }

    func testTheQueryMatchesTheNameCaseInsensitively() {
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "token").map(\.id), ["derby"])
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "TOKEN").map(\.id), ["derby"])
    }

    // The id is what the config keys, the directory and the docs all use.
    // Somebody who knows an extension as "derby" should not have to remember
    // that it is called "Token Derby" to find it.
    func testTheQueryMatchesTheIDAndTheDescription() {
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "derby").map(\.id), ["derby"])
        XCTAssertEqual(ExtensionCatalog.matching(sample, query: "memory").map(\.id), ["system"])
    }

    func testAQueryThatMatchesNothingReturnsNothingRatherThanEverything() {
        XCTAssertTrue(ExtensionCatalog.matching(sample, query: "zzz").isEmpty)
    }

    // Filtering is exactly the case that made reconcileSelection matter: the
    // method existed from the start and nothing but a test ever called it, so a
    // selection could point at a row that is no longer on screen and Enter
    // would silently do nothing.
    //
    // It moves to what is left rather than to nothing, which was only half the
    // fix: an empty selection leaves Enter doing exactly the nothing this was
    // written about, under a footer still advertising it.
    func testAQueryThatHidesTheSelectedRowMovesItToWhatIsLeft() {
        let c = catalog()
        c.selection = .row("derby")
        c.reconcileSelection(among: ExtensionCatalog.matching(sample, query: "system"))
        XCTAssertEqual(c.selectedID, "system")
    }

    func testAQueryThatStillShowsTheSelectedRowKeepsIt() {
        let c = catalog()
        c.selection = .row("derby")
        c.reconcileSelection(among: ExtensionCatalog.matching(sample, query: "derby"))
        XCTAssertEqual(c.selectedID, "derby")
    }

    func testMatchingPreservesTheOrderItWasGiven() {
        // The rows arrive already sorted — refusals first, then installed — and
        // a filter that reordered them would move the selection under the user.
        let rows = ExtensionCatalog.matching(sample, query: "e")
        XCTAssertEqual(rows.map(\.id), sample.filter { rows.contains($0) }.map(\.id))
    }

    // MARK: - Configurability

    func testOnlyAnInstalledExtensionThatDeclaredAKeyIsConfigurable() {
        let key = ExtensionManifest.ConfigKey(key: "STACKNUDGE_EXT_DERBY_ORG",
                                              label: nil, help: nil, placeholder: nil)
        XCTAssertTrue(row("derby", name: "D", installed: true, config: [key]).isConfigurable)
        // Nothing declared: there is no form to render.
        XCTAssertFalse(row("derby", name: "D", installed: true).isConfigurable)
        // Not installed: there is nowhere for the value to take effect.
        XCTAssertFalse(row("derby", name: "D", config: [key]).isConfigurable)
    }

    func testTheCardListsTheKeysRatherThanTheirLabels() {
        // This line is about what the extension can read, and the key is the
        // thing a reviewer recognises from the manifest.
        let keys = [ExtensionManifest.ConfigKey(key: "STACKNUDGE_EXT_A", label: "Alpha",
                                                help: nil, placeholder: nil),
                    ExtensionManifest.ConfigKey(key: "STACKNUDGE_EXT_B", label: nil,
                                                help: nil, placeholder: nil)]
        XCTAssertEqual(row("derby", name: "D", config: keys).configKeyList,
                       "STACKNUDGE_EXT_A, STACKNUDGE_EXT_B")
    }
}
