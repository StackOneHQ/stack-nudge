import Foundation

// What the widget shows for an extension that opted in: its header badge while
// the tone is worth interrupting for, the trailing text beside it, and the tab
// label so the chip says whose it is. Derived from the document the tab already
// renders, so an extension has nothing new to produce.
struct ExtensionGlance: Equatable, Identifiable {
    let id: String
    let label: String
    let text: String
    let tone: ExtensionDocument.Tone
    let trailing: String?
    // The extension has stopped refreshing: see ExtensionHost.glance. Drawn
    // dimmed, and `trailing` has already gone.
    var stale = false
}

// Per-extension pane state, and the one place that decides when to spawn.
// Separate from PanelNav because nav is already large and this is genuinely its
// own concern: nav owns which tab you're looking at, this owns what's in it.
//
// Main-thread only, like the rest of the view models here — the spawn is the
// one thing that isn't, and it hops back before touching any of this.
final class ExtensionHost: ObservableObject {

    // Why a pane looks the way it does. `stale` and `broken` differ in whether
    // there is anything left to show: a transient failure with a document in
    // hand keeps the document and marks it old, while the same failure on a
    // cold pane has nothing to fall back to and has to say so plainly.
    enum Status: Equatable {
        case idle
        case loading
        case stale(String)
        case broken(String)

        var message: String? {
            switch self {
            case .idle, .loading:                    return nil
            case .stale(let why), .broken(let why):  return why
            }
        }
    }

    struct Pane: Equatable {
        var document: ExtensionDocument?
        var status: Status = .idle
        // When the last fetch *succeeded*, and when one was last *tried*. They
        // have to be separate: scheduling off updatedAt alone meant a failing
        // extension was permanently overdue, so a 30s interval collapsed to the
        // 5s ticker cadence and stayed there — 18 spawns in 120s, forever.
        var updatedAt: Date?
        var attemptedAt: Date?
        // Whether the last attempt failed in a way that is worth trying again.
        // A timeout or a non-zero exit is; a missing script or a document that
        // doesn't parse is not — those need the extension fixed, and retrying
        // one on every panel appearance is churn nobody asked for. `.broken`
        // alone cannot answer this: it covers both a transient failure with
        // nothing yet to show and a permanently broken extension.
        var lastFailureWasTransient = false
        // A fetch is in flight that is meant to *replace* what is on screen
        // rather than top it up, so the pane shows its loading state instead of
        // the previous document.
        //
        // Only opening the tab and asking for a refresh set this, never the
        // scheduled poll: blanking the pane every interval while somebody is
        // watching it is the periodic flicker this pane already had once. The
        // difference that matters is that a document from before you opened the
        // tab may not be about the same thing at all — the Derby's was a race
        // that had since finished, so the pane showed one race and then
        // silently became another.
        var supersedingFetch = false
        // Survives a refresh by id rather than index, so a row that moves up
        // the list stays selected and a row that disappears deselects instead
        // of silently pointing at whatever took its place.
        var selectedRow: String?
        // One invocation in flight per extension. Two concurrent spawns of the
        // same script would race to publish, and the loser's document would
        // overwrite the winner's for no reason anyone could see.
        var busy = false
    }

    @Published private(set) var panes: [String: Pane] = [:]
    @Published private(set) var manifests: [ExtensionManifest] = []
    // Directories that looked like extensions and weren't loadable. Surfaced
    // rather than dropped — see ExtensionRuntime.Discovery.
    @Published private(set) var refused: [ExtensionRuntime.Refusal] = []
    // Each running service extension's supervisor state, as last reported.
    // Nothing renders it yet; Settings will.
    @Published private(set) var services: [String: ServiceSupervisor.State] = [:]
    // What each service last offered for its `dynamic` config keys, by
    // extension then key. Kept when the process stops, so a picker still has
    // something to step through while it restarts; dropped with the extension.
    @Published private(set) var choices: [String: [String: [ConfigOption]]] = [:]

    // Signals the service extensions hold. PanelController reacts to them
    // (presence locks the screen) through the registry's onChange.
    let signals: SignalRegistry

    private let runner: (ExtensionManifest, String?, String?) -> ExtensionRuntime.Fetch
    private let onTabsChanged: ([ExtensionTab]) -> Void
    private let onRefusalsChanged: (Int) -> Void
    private let onGlancesChanged: ([ExtensionGlance]) -> Void
    // A service's feed event to post, with the extension's id and name, and a
    // retract to apply (id, key). Set by the app, which owns the Events queue.
    var onFeed: (String, String, ServiceProtocol.FeedPost) -> Void = { _, _, _ in }
    var onRetract: (String, String) -> Void = { _, _ in }
    // The extension stopped answering its feed actions (it stopped, is
    // restarting, or broke), so its events lose them. A running process sends
    // its live ones again, replacing the old by key.
    var onFeedActionsLapsed: (String) -> Void = { _ in }
    // A granted command to act on, with the extension's id: focus a session
    // by handle, open the panel on a tab.
    // Both are refused, and logged, while `actionsEnabled` says no.
    var actionsEnabled: () -> Bool = { false }
    var onFocus: (String, String) -> Void = { _, _ in }
    var onOpenPanel: (String, String) -> Void = { _, _ in }
    // The session a `deliver` names, as the app knows it right now. Set by
    // the app from SessionStore; nil for a handle it doesn't know.
    var deliveryTarget: (String) -> DeliveryTarget? = { _ in nil }
    // Writes the framed note into the socket and says how it went: nil when it
    // went in, else why not. Called on main; completes on main. A test swaps
    // it for one that never touches a socket.
    var passNote: (_ text: String, _ socket: String, _ pid: Int,
                   _ done: @escaping (String?) -> Void) -> Void = { text, socket, pid, done in
        DispatchQueue.global(qos: .userInitiated).async {
            let result = SessionDelivery.pass(text, intoSocket: socket, pid: pid)
            DispatchQueue.main.async {
                if case .failure(let failure) = result { done(failure.reason) } else { done(nil) }
            }
        }
    }
    // Every delivery that got as far as the socket, for the audit line in
    // Events.
    var onDelivery: (DeliveryRecord) -> Void = { _ in }
    private var deliveryGate = DeliveryGate()
    // A time as the frame tells a session it, from the host's clock: when a
    // link ends.
    var clockLabel: (TimeInterval) -> String = { seconds in
        DateFormatter.localizedString(from: Date(timeIntervalSince1970: seconds), dateStyle: .none, timeStyle: .short)
    }
    // The sessions as last reported, for `event:session`: what changes is
    // sent to every running service that was granted it, and the whole list
    // to one that has just started.
    private(set) var sessionSnapshots: [SessionSnapshot] = []
    // The quota windows as last reported, for `event:usage`, kept and
    // replayed the same way.
    private(set) var usageSnapshots: [UsageSnapshot] = []
    // Whether GitHub activity is on, and your open PRs as last reported, for
    // `event:github`, kept and replayed the same way.
    private(set) var githubOn = false
    private(set) var githubSnapshots: [GitHubSnapshot] = []
    // What was last published, so an unchanged glance doesn't redraw the widget
    // on every scheduled refresh.
    private var publishedGlances: [ExtensionGlance] = []
    private let background: (@escaping () -> Void) -> Void
    private let toMain: (@escaping () -> Void) -> Void

    // MARK: Service extensions

    typealias SupervisorFactory = (ExtensionManifest, [ExtensionCapability],
                                   @escaping (ServiceSupervisor.Event) -> Void) -> ServiceSupervisor

    private struct Service {
        let manifest: ExtensionManifest
        // What the tier allows, before signals are handed out. Compared on
        // every load, so a change of tier restarts the process with the new
        // grant rather than leaving it running on the old one.
        let allowed: [ExtensionCapability]
        // What it was actually given: `allowed` less any signal another
        // extension holds.
        let granted: [ExtensionCapability]
        let supervisor: ServiceSupervisor
        // Which supervisor an event came from. An old one still winding down
        // after an update shares the id with its replacement.
        let token: UUID
    }

    private let tiers: () -> [String: ExtensionTier]
    private let makeSupervisor: SupervisorFactory
    private var running: [String: Service] = [:]
    // Supervisors told to stop that haven't finished. A replacement waits for
    // its predecessor, so there is never more than one process per extension.
    private var stopping: [String: ServiceSupervisor] = [:]
    private var wanted: [String: (manifest: ExtensionManifest, allowed: [ExtensionCapability])] = [:]
    private var shuttingDown = false
    // Services whose tab shows a document from the process running now. One
    // started since its last document still shows the dead process's, which
    // its keys must not be resolved against.
    private var freshDocument: Set<String> = []
    // MCP tool calls handed to an extension and not yet answered, by call id.
    private var mcpCalls: [Int: (id: String, complete: ([String: Any]) -> Void)] = [:]
    private var nextMCPCall = 0
    // Told when an extension's MCP tools or event types come or go, and when
    // one emits an event (the app passes both to the MCP server).
    var onMCPChanged: (() -> Void)?
    var onMCPEvent: ((String, [String: Any], String?) -> Void)?
    private var extensionLog = ExtensionLog()
    private let writeLog: (String) -> Void
    private let now: () -> TimeInterval

    // `runner` is injected so the store can be driven with canned outcomes in
    // tests; the default spawns for real. It is called on a background queue,
    // so it takes and returns values rather than touching this object.
    //
    // The two hops are injected for the same reason RefreshGate injects its
    // timer: run them inline and the whole invocation becomes synchronous, so a
    // test can assert on the in-flight gate rather than on a race with it.
    init(onTabsChanged: @escaping ([ExtensionTab]) -> Void = { _ in },
         onRefusalsChanged: @escaping (Int) -> Void = { _ in },
         onGlancesChanged: @escaping ([ExtensionGlance]) -> Void = { _ in },
         background: @escaping (@escaping () -> Void) -> Void
             = { DispatchQueue.global(qos: .utility).async(execute: $0) },
         toMain: @escaping (@escaping () -> Void) -> Void
             = { DispatchQueue.main.async(execute: $0) },
         runner: @escaping (ExtensionManifest, String?, String?) -> ExtensionRuntime.Fetch
             = { ExtensionRuntime.fetch($0, action: $1, row: $2) },
         tiers: @escaping () -> [String: ExtensionTier] = { ExtensionTiers.read() },
         // In memory unless given a path. The app passes the real record; a
         // test that builds a host never writes to the user's.
         signals: SignalRegistry = SignalRegistry(),
         makeSupervisor: @escaping SupervisorFactory = { manifest, granted, onEvent in
             ServiceSupervisor.live(manifest: manifest,
                                    directory: ExtensionRuntime.directory(for: manifest.id) ?? "",
                                    granted: granted, onEvent: onEvent)
         },
         // Where log lines go, and the clock their allowance is counted on.
         writeLog: @escaping (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) },
         now: @escaping () -> TimeInterval = { Date().timeIntervalSince1970 }) {
        self.onTabsChanged = onTabsChanged
        self.onRefusalsChanged = onRefusalsChanged
        self.onGlancesChanged = onGlancesChanged
        self.background = background
        self.toMain = toMain
        self.runner = runner
        self.tiers = tiers
        self.makeSupervisor = makeSupervisor
        self.signals = signals
        self.writeLog = writeLog
        self.now = now
    }

    func pane(_ id: String) -> Pane { panes[id] ?? Pane() }

    // Plants pane state so a test can exercise a gate that only opens mid-flight
    // — the busy guard in particular, which is otherwise only reachable through
    // a race. Production state always goes through invoke/finish.
    func replacePaneForTesting(_ pane: Pane, on id: String) { panes[id] = pane }

    func manifest(_ id: String) -> ExtensionManifest? { manifests.first { $0.id == id } }

    // MARK: - Discovery

    func load(_ discovery: ExtensionRuntime.Discovery? = nil) {
        let found = discovery ?? ExtensionRuntime.discover()
        let tiers = self.tiers()
        var installed: [ExtensionManifest] = []
        var refusals = found.refused
        for manifest in found.installed {
            let tier = tiers[manifest.id] ?? .view
            // Refused rather than shown as a tab that never fills: its `run`
            // was written to stay up, so it can't be run as a view instead.
            if manifest.mode == .service, !tier.allowsServiceMode {
                refusals.append(.init(id: manifest.id,
                                      reason: "service mode needs the service tier; it has \(tier.rawValue)"))
                continue
            }
            installed.append(manifest)
        }
        manifests = installed
        refused = refusals
        // Still reported to stderr, but no longer only there: the Settings
        // browser renders these now, which is what the published property was
        // added for. The log line stays because a refusal at launch happens
        // before anybody opens Settings.
        for refusal in refusals {
            writeLog(ExtensionLog.line(refusal.id, "not loaded — \(refusal.reason)"))
        }
        // Drop state for anything no longer installed, so reinstalling an
        // extension doesn't resurrect the document from its previous life.
        let live = Set(manifests.map(\.id))
        panes = panes.filter { live.contains($0.key) }
        choices = choices.filter { live.contains($0.key) }
        // Only those that asked for a tab get one, and with it a ⌘N slot.
        // A settings-only extension appears as a Settings category instead.
        onTabsChanged(manifests.filter(\.hasTab).map(\.tabEntry))
        onRefusalsChanged(refused.count)
        publishGlances()

        wanted = [:]
        for manifest in manifests where manifest.mode == .service {
            wanted[manifest.id] = (manifest, ExtensionTier.grants(for: manifest,
                                                                  tier: tiers[manifest.id] ?? .view))
        }
        // A recorded holder that is gone, refused, or no longer granted the
        // signal gives it up, so the next one in line can have it.
        let wanted = self.wanted
        signals.forgetHolders { signal, id in
            wanted[id]?.allowed.contains(signal.capability) == true
        }
        reconcileServices()
    }

    // MARK: - Invocation

    // The pane came on screen: a tab switch, the panel returning, or the pill
    // expanding onto the tab someone left it on.
    //
    // One floor for all of them, because the view cannot tell them apart. In
    // compact mode — the default, and effectively the only mode — collapsing to
    // the pill removes this pane from the view tree entirely, so expanding it
    // again fires `onAppear` exactly as switching tabs does. An earlier version
    // of this tried to treat a switch as explicit and exempt it from the floor;
    // that put the exemption on the path everyone actually uses and the floor
    // on one almost nobody does, so every press of the hotkey spawned a script.
    //
    // ⌘R is the deliberate override. See `forceRefresh`.
    func tabAppeared(_ id: String, now: Date = Date()) {
        guard let manifest = manifest(id), manifest.refresh.onOpen else { return }
        let pane = self.pane(id)
        // A pane whose last attempt failed *transiently* and has nothing to
        // show is not protected by the floor. The floor exists so that showing
        // a window cannot spawn a script redundantly, and retrying a timeout is
        // not redundant — it is the whole reason somebody is looking at the tab
        // again. Without it a transient failure stuck for a full interval, and
        // switching away and back did nothing, which is what a person tries
        // first and what worked before the floor existed.
        //
        // Deliberately not every documentless pane. A missing script or a
        // document that doesn't parse is not going to come good by being run
        // again on every panel appearance; those want the extension fixed.
        let worthRetrying = pane.document == nil && pane.lastFailureWasTransient
        if !worthRetrying, let attemptedAt = pane.attemptedAt,
           now.timeIntervalSince(attemptedAt) < TimeInterval(Self.reopenFloor(manifest)) {
            return
        }
        refresh(id, superseding: true)
    }

    // What ⌘R does: refetch now, whatever the floor says.
    //
    // The floor exists so that showing a window cannot spawn a script, which is
    // a thing that happens to a user rather than something they ask for. This
    // is the opposite, and without it an extension declaring no actions of its
    // own has no way to refresh at all — the floor would otherwise have taken
    // away the switch-away-and-back that used to serve as one.
    func forceRefresh(_ id: String) {
        // On a service, ⌘R is offered only once it has given up, and means
        // try again. See `tabKeys`.
        if manifest(id)?.mode == .service { return retryService(id) }
        refresh(id, superseding: true)
    }

    // How stale a pane must be before coming on screen refetches it.
    //
    // The manifest's own interval, not the schema's minimum. Those are
    // different numbers and using the minimum was wrong: it is the fastest any
    // extension is *permitted* to poll (ExtensionManifest clamps declared
    // intervals up to it), not the cadence this one chose. An extension asking
    // for 600s against a rate-limited API would have been spawned every 5
    // seconds by someone toggling the panel — 120x what it declared.
    //
    // Reopening sooner than the interval leaves the pane showing data younger
    // than the extension itself called acceptable, which is what it asked for.
    // An onOpen-only extension has no interval to read, so it keeps the
    // minimum.
    static func reopenFloor(_ manifest: ExtensionManifest) -> Int {
        max(ExtensionManifest.minimumIntervalSeconds,
            manifest.refresh.intervalSeconds ?? ExtensionManifest.minimumIntervalSeconds)
    }

    // The extension's settings were saved. A view runs again with the new
    // environment; a running service is sent the new values without a restart,
    // and keeps them for its next one.
    func configChanged(_ id: String, configValues: [String: String] = ConfigFile.read()) {
        guard let manifest = manifest(id) else { return }
        guard manifest.mode == .service else { return refresh(id) }
        guard let service = running[id] else { return }
        let (environment, config) = ServiceSupervisor.configuration(for: service.manifest,
                                                                     configValues: configValues)
        service.supervisor.reconfigure(environment: environment, config: config)
    }

    func refresh(_ id: String, superseding: Bool = false) {
        _ = invoke(id, action: nil, row: nil, superseding: superseding)
    }

    // A press while busy is ignored rather than queued: the user pressed it
    // because nothing visible happened yet, and queueing would run it twice.
    // True when the run started.
    @discardableResult
    func perform(action: String, row: String?, on id: String) -> Bool {
        invoke(id, action: action, row: row)
    }

    // MARK: - Scheduled refresh

    // Whether a scheduled refresh is owed. `whileFocusedOnly` exists because
    // the only thing these panes are useful for is being looked at: an
    // extension that polls a remote service every 30s while the panel is hidden
    // is spending someone's battery and someone's rate limit to update a view
    // nobody can see.
    static func isDue(_ manifest: ExtensionManifest,
                      pane: Pane,
                      visible: Bool,
                      now: Date) -> Bool {
        guard let interval = manifest.refresh.intervalSeconds, interval > 0 else { return false }
        guard !pane.busy else { return false }
        if manifest.refresh.whileFocusedOnly && !visible { return false }
        // No fetch yet at all. A focused-only pane leaves the first one to
        // onOpen (or the user), so its interval doesn't start until something
        // has been tried. A background one is due straight away: it polls so
        // that it can act while nobody is looking, and waiting for its tab to
        // be opened meant it did nothing after every launch, login or update
        // until somebody happened to open it.
        guard let attemptedAt = pane.attemptedAt else { return !manifest.refresh.whileFocusedOnly }
        // Measured from the last *attempt*, not the last success — otherwise a
        // broken extension is overdue on every tick and polls at the ticker's
        // cadence instead of its own.
        return now.timeIntervalSince(attemptedAt) >= TimeInterval(interval)
    }

    func tick(visibleTab: String?, now: Date = Date()) {
        for manifest in manifests
        where Self.isDue(manifest, pane: pane(manifest.id),
                         visible: visibleTab == manifest.id, now: now) {
            refresh(manifest.id)
        }
        // A glance goes stale with time as well as with failures, and an
        // extension that isn't being polled sends nothing that would notice.
        // Publishing only on change keeps this from redrawing the widget.
        publishGlances(now: now)
    }

    // MARK: - Selection and keys

    func selectRow(_ row: String?, on id: String) {
        var pane = self.pane(id)
        pane.selectedRow = row
        panes[id] = pane
    }

    func moveSelection(on id: String, by delta: Int) {
        let rows = pane(id).document?.rows ?? []
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex { $0.id == pane(id).selectedRow }
        // No selection yet: ↓ takes the first row and ↑ the last, so either
        // arrow is a way in rather than one of them doing nothing.
        let next = current.map { min(max($0 + delta, 0), rows.count - 1) }
            ?? (delta > 0 ? 0 : rows.count - 1)
        selectRow(rows[next].id, on: id)
    }

    // The selected row's binding wins over the document's, so a row-level "o"
    // can mean "open this one" while the same letter at document level means
    // something global. Nothing is resolved while an invocation is in flight.
    static func resolve(key: String,
                        in document: ExtensionDocument,
                        selectedRow: String?) -> (action: String, row: String?)? {
        if let selectedRow, let row = document.rows.first(where: { $0.id == selectedRow }),
           let action = row.actions.first(where: { $0.key == key }) {
            return (action.id, row.id)
        }
        if let action = document.actions.first(where: { $0.key == key }) {
            return (action.id, nil)
        }
        return nil
    }

    // True when the key belonged to this extension. The caller swallows it
    // either way — an unbound letter must not fall through to another tab's
    // handler — but the return says whether anything was run or sent.
    //
    // A view runs `run --action` for it. A service is sent an `action` line
    // instead, only while it's running: the keys `tabKeys` offers, so the
    // footer and a key press agree on what does something.
    @discardableResult
    func handle(key: String, on id: String) -> Bool {
        let pane = self.pane(id)
        guard let mode = manifest(id)?.mode, tabKeys(id).actions, !pane.busy,
              let document = pane.document,
              let hit = Self.resolve(key: key, in: document, selectedRow: pane.selectedRow)
        else { return false }
        if mode == .service {
            guard let service = running[id] else { return false }
            service.supervisor.perform(action: hit.action, row: hit.row)
            return true
        }
        perform(action: hit.action, row: hit.row, on: id)
        return true
    }

    private func invoke(_ id: String, action: String?, row: String?,
                        superseding: Bool = false) -> Bool {
        // A service's documents come from its own process. Running `run` as a
        // one-shot fetch would start a second copy beside it.
        guard let manifest = manifest(id), manifest.mode == .view else { return false }
        var pane = self.pane(id)
        guard !pane.busy else { return false }
        pane.busy = true
        pane.status = .loading
        // Nothing on screen yet means nothing to supersede; the cold state is
        // already what gets drawn.
        pane.supersedingFetch = superseding && pane.document != nil
        panes[id] = pane

        let runner = self.runner
        background { [weak self] in
            let result = runner(manifest, action, row)
            self?.toMain { self?.finish(id, result) }
        }
        return true
    }

    // Visible for tests, which drive the store without a real spawn.
    func finish(_ id: String, _ result: ExtensionRuntime.Fetch) {
        var pane = self.pane(id)
        pane.busy = false
        pane.attemptedAt = Date()
        // Cleared whatever the outcome: a fetch that failed has not superseded
        // anything, so the previous document comes back with its stale marker
        // rather than the pane sitting on "Loading…" forever.
        pane.supersedingFetch = false
        switch result {
        case .ok(let document):
            pane.lastFailureWasTransient = false
            pane.document = document
            pane.updatedAt = Date()
            pane.status = .idle
            // A selection pointing at a row the new document doesn't have would
            // make ⏎ a no-op with a highlight still drawn somewhere.
            if let selected = pane.selectedRow,
               !document.rows.contains(where: { $0.id == selected }) {
                pane.selectedRow = nil
            }
        case .transient(let why):
            // Only a pane that has something to show can go stale; otherwise
            // "showing old data" would be a claim about an empty pane.
            pane.lastFailureWasTransient = true
            pane.status = pane.document == nil ? .broken(why) : .stale(why)
        case .missing(let why), .malformed(let why):
            pane.lastFailureWasTransient = false
            pane.status = .broken(why)
        }
        panes[id] = pane
        publishGlances()
    }

    // MARK: - Glances

    // How many of its own intervals a glance's document may go without a
    // successful refresh before the chip says so.
    static let glanceStaleAfterIntervals = 2

    // Only warning and danger. A glance is a request to be looked at, and
    // "CLEAR" or a neutral count on the widget all day is how a chip turns
    // into wallpaper.
    //
    // Kept through a failed refresh, like the document it comes from: the tab
    // marks that document stale rather than dropping it. But once a couple of
    // intervals have passed without a good one, whether the extension is failing
    // or nothing is polling it, the glance is marked stale and loses `trailing`:
    // a countdown frozen on the widget for hours is wrong. Dimmed rather than
    // dropped, because a chip that vanishes reads as "all clear".
    static func glance(for manifest: ExtensionManifest, pane: Pane,
                       now: Date = Date()) -> ExtensionGlance? {
        // The chip opens the tab, so an extension without one has no chip.
        guard manifest.glance, manifest.hasTab,
              let header = pane.document?.header, let badge = header.badge,
              badge.tone == .warning || badge.tone == .danger else { return nil }
        let stale: Bool
        if manifest.mode == .service {
            // A service sends a document when something changes, not on a
            // clock, so its age says nothing. What does is whether the process
            // behind it is still up, which the pane's status already tracks.
            stale = pane.status != .idle
        } else {
            let limit = TimeInterval(glanceStaleAfterIntervals * reopenFloor(manifest))
            stale = pane.updatedAt.map { now.timeIntervalSince($0) > limit } ?? false
        }
        return ExtensionGlance(id: manifest.id, label: manifest.tab.label, text: badge.text,
                               tone: badge.tone, trailing: stale ? nil : header.trailing,
                               stale: stale)
    }

    var glances: [ExtensionGlance] { glances(now: Date()) }

    func glances(now: Date) -> [ExtensionGlance] {
        manifests.compactMap { Self.glance(for: $0, pane: pane($0.id), now: now) }
    }

    private func publishGlances(now: Date = Date()) {
        let current = glances(now: now)
        guard current != publishedGlances else { return }
        publishedGlances = current
        onGlancesChanged(current)
    }

    // MARK: - Services

    // Which keys an extension's tab answers, for the router and the footer to
    // agree on. A view's ⌘R refetches and its document's actions run it. A
    // service's documents arrive by themselves, so it has no refresh, and its
    // actions are sent to it as `action` lines, only while it's running. Its
    // ⌘R comes back only once it is broken, as the way to try again.
    struct TabKeys: Equatable {
        // The ⌘R hint's label, or nil when ⌘R does nothing here.
        var refresh: String?
        var actions: Bool

        static let view = TabKeys(refresh: "Refresh", actions: true)
    }

    static func tabKeys(mode: ExtensionManifest.Mode, state: ServiceSupervisor.State?) -> TabKeys {
        guard mode == .service else { return .view }
        switch state {
        case .broken?:  return TabKeys(refresh: "Retry", actions: false)
        case .running?: return TabKeys(refresh: nil, actions: true)
        default:        return TabKeys(refresh: nil, actions: false)
        }
    }

    func tabKeys(_ id: String) -> TabKeys {
        var keys = Self.tabKeys(mode: manifest(id)?.mode ?? .view, state: services[id])
        // Running again after a restart, but still showing what the process
        // before it sent: its actions wait for the new process's document.
        if manifest(id)?.mode == .service, !freshDocument.contains(id) { keys.actions = false }
        return keys
    }

    // A fresh supervisor, so a fresh crash window: the user has asked, and
    // presumably fixed whatever it was.
    private func retryService(_ id: String) {
        guard case .broken? = services[id] else { return }
        stopService(id)
    }

    // Brings the running supervisors in line with what is installed: stops
    // what was removed or changed (an update, a new tier, a signal it was
    // refused that has since come free), and starts what is missing once any
    // predecessor has gone.
    //
    // Started in id order, so that when nobody has a signal on record, which
    // extension gets it is the same every launch rather than whatever order a
    // dictionary happened to iterate in. Once given, the record decides.
    private func reconcileServices() {
        guard !shuttingDown else { return }
        for (id, service) in running {
            let signalCameFree = AppSignal.allCases.contains {
                service.allowed.contains($0.capability) && !service.granted.contains($0.capability)
                    && signals.holders[$0] == nil
            }
            guard let want = wanted[id], want.manifest == service.manifest,
                  want.allowed == service.allowed, !signalCameFree else {
                stopService(id)
                continue
            }
        }
        for id in wanted.keys.sorted() where running[id] == nil && stopping[id] == nil {
            guard let want = wanted[id] else { continue }
            startService(want.manifest, allowed: want.allowed)
        }
    }

    private func startService(_ manifest: ExtensionManifest, allowed: [ExtensionCapability]) {
        let id = manifest.id
        // Signals are handed out here, first come first kept. One already held
        // by another extension is left out of the grant, so `hello` tells this
        // one the truth about what it can set.
        var granted = allowed
        for signal in AppSignal.allCases where granted.contains(signal.capability) {
            if !signals.claim(signal, by: id) {
                granted.removeAll { $0 == signal.capability }
                log(id, "not given \(signal.rawValue) \u{2014} \(signals.refusals[id]?.message ?? "it is held")")
            }
        }
        let token = UUID()
        let supervisor = makeSupervisor(manifest, granted) { [weak self] event in
            self?.toMain { self?.serviceEvent(event, from: id, token: token) }
        }
        running[id] = Service(manifest: manifest, allowed: allowed, granted: granted,
                              supervisor: supervisor, token: token)
        services[id] = .stopped
        supervisor.start()
    }

    private func stopService(_ id: String) {
        guard let service = running.removeValue(forKey: id) else { return }
        onFeedActionsLapsed(id)
        deliveryGate.forget(extensionID: id)
        if !service.manifest.mcp.isEmpty {
            failMCPCalls(for: id, "the extension stopped")
            onMCPChanged?()
        }
        // Released now rather than when the process is finally gone: the
        // extension is no longer one the app listens to, so whatever it last
        // said must not keep acting.
        signals.release(id)
        services[id] = nil
        // Held here until the stop completes. This is the supervisor's only
        // strong reference, and letting go of it early would skip the polite
        // stop for the SIGKILL in its deinit.
        stopping[id] = service.supervisor
        service.supervisor.stop { [weak self] in
            self?.toMain {
                self?.stopping[id] = nil
                self?.reconcileServices()
            }
        }
    }

    // Quitting. Blocks until every service has gone or `timeout` passes, which
    // is the stop sequence's own worst case: a process left behind would carry
    // on running with nobody to stop it. The supervisors finish on their own
    // queues, so waiting here on main can't hold them up.
    func stopServices(waitingUpTo timeout: TimeInterval = 6) {
        shuttingDown = true
        wanted = [:]
        // Every supervisor is held until the wait is over: the stop runs on
        // its own queue, and one released before then would deinit and kill
        // its process outright instead of asking it to stop.
        let supervisors = running.values.map(\.supervisor) + Array(stopping.values)
        for id in running.keys { signals.release(id) }
        running = [:]
        services = [:]
        let group = DispatchGroup()
        for supervisor in supervisors {
            group.enter()
            supervisor.stop { group.leave() }
        }
        withExtendedLifetime(supervisors) {
            _ = group.wait(timeout: .now() + timeout)
        }
    }

    private func serviceEvent(_ event: ServiceSupervisor.Event, from id: String, token: UUID) {
        guard running[id]?.token == token else { return }
        switch event {
        case .state(let state):
            services[id] = state
            serviceStateChanged(id, state)
        case .document(let document):
            freshDocument.insert(id)
            // Exactly the path a view fetch takes, so the tab can't tell them apart.
            finish(id, .ok(document))
        case .malformedDocument(let why):
            finish(id, .malformed(why))
        case .signal(let name, let value):
            if let refusal = signals.set(name, to: value, from: id) {
                log(id, "signal refused \u{2014} \(refusal.message)")
            }
        case .choices(let key, let options):
            // Only for a key it declared as dynamic. Anything else would put
            // values into a picker the manifest never agreed to, or make a
            // fixed list say something its manifest doesn't.
            guard let declared = running[id]?.manifest.config.first(where: { $0.key == key }),
                  declared.kind == .dynamic else {
                return log(id, "sent choices for \(key), which it didn't declare as dynamic")
            }
            choices[id, default: [:]][key] = options
        case .feed(var post):
            guard let service = running[id] else { return }
            // A row naming a session says ⏎ passes the note into it, which is
            // only true for an extension that may deliver.
            if !service.granted.contains(.sessionDeliver) { post.session = nil }
            onFeed(id, service.manifest.name, post)
        case .retract(let key):
            onRetract(id, key)
        case .focus(let session):
            if let why = ExtensionCommands.actionsRefusal(.focus, actionsOn: actionsEnabled()) {
                return log(id, "focus refused \u{2014} \(why)")
            }
            onFocus(id, session)
        case .openPanel(let tab):
            if let why = ExtensionCommands.actionsRefusal(.openPanel, actionsOn: actionsEnabled()) {
                return log(id, "open-panel refused \u{2014} \(why)")
            }
            onOpenPanel(id, tab)
        case .mcpResult(let callID, let result, let isError):
            completeMCPCall(callID, from: id, result: result, isError: isError)
        case .mcpEvent(let name, let data, let eventID):
            // Only a type it declared: the server lists those, and a client
            // subscribed to the list's contract.
            guard running[id]?.manifest.mcp.events.contains(where: { $0.name == name }) == true else {
                return log(id, "sent mcp.event \(name), which it didn't declare")
            }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            onMCPEvent?(ExtensionMCP.toolName(id, name), object, eventID)
        case .deliver(let request, let generation):
            deliver(request, generation: generation, from: id)
        case .unlink(let link):
            deliveryGate.unlink(extensionID: id, link: link)
            log(id, "link \(link) ended")
        case .degraded(let why):
            log(id, "degraded \u{2014} \(why)")
        case .problem(let why):
            log(id, why)
        }
    }

    private func serviceStateChanged(_ id: String, _ state: ServiceSupervisor.State) {
        // Its tools and events are offered only while it runs.
        if running[id]?.manifest.mcp.isEmpty == false {
            if state != .running { failMCPCalls(for: id, "the extension stopped") }
            onMCPChanged?()
        }
        var pane = self.pane(id)
        switch state {
        case .starting:
            freshDocument.remove(id)
            if pane.document == nil { pane.status = .loading }
        case .running:
            pane.status = pane.document == nil ? .loading : .idle
            // Everything a listener would have heard had it been running all
            // along, so it starts with the whole list.
            if let service = running[id] {
                for snapshot in sessionSnapshots where snapshot.state != .ended {
                    service.supervisor.send(event: "session", fields: snapshot.fields)
                }
                for window in usageSnapshots {
                    service.supervisor.send(event: "usage", fields: window.fields)
                }
                service.supervisor.send(event: "github", fields: Self.githubStatus(githubOn))
                for pr in githubSnapshots {
                    service.supervisor.send(event: "github", fields: pr.fields)
                }
            }
        case .restarting(let delay):
            // A dead holder must not leave the app acting on what it last said.
            signals.reset(id)
            onFeedActionsLapsed(id)
            deliveryGate.forget(extensionID: id)
            let why = "restarting in \(Int(delay.rounded(.up)))s"
            pane.lastFailureWasTransient = true
            pane.status = pane.document == nil ? .broken(why) : .stale(why)
        case .broken(let termination):
            signals.reset(id)
            onFeedActionsLapsed(id)
            deliveryGate.forget(extensionID: id)
            pane.lastFailureWasTransient = false
            pane.status = .broken(Self.brokenMessage(termination))
        case .stopping, .stopped:
            return
        }
        panes[id] = pane
        publishGlances()
    }

    // The app's sessions changed. Each one that's new or different, or gone,
    // goes to the running services; the supervisor drops it for any not
    // granted `event:session`.
    func updateSessions(_ snapshots: [SessionSnapshot]) {
        let changes = SessionSnapshot.changes(from: sessionSnapshots, to: snapshots)
        sessionSnapshots = snapshots
        guard !changes.isEmpty else { return }
        for change in changes { broadcast(event: "session", fields: change.fields) }
    }

    // A quota window changed. Each new or changed one, and each that's gone,
    // goes to the running services; the supervisor drops it for any not
    // granted `event:usage`.
    func updateUsage(_ snapshots: [UsageSnapshot]) {
        let changes = UsageSnapshot.changes(from: usageSnapshots, to: snapshots)
        usageSnapshots = snapshots
        guard !changes.isEmpty else { return }
        for change in changes { broadcast(event: "usage", fields: change.fields) }
    }

    // GitHub activity turned on or off, or your open PRs changed. A status
    // event goes out when `on` changes, then each PR that's new, changed or
    // gone; off marks every PR gone. The supervisor drops it for any not
    // granted `event:github`.
    func updateGitHub(on: Bool, _ prs: [GitHubSnapshot]) {
        let changes = GitHubSnapshot.changes(from: githubSnapshots, to: on ? prs : [])
        let statusChanged = on != githubOn
        githubOn = on
        githubSnapshots = on ? prs : []
        if statusChanged { broadcast(event: "github", fields: Self.githubStatus(on)) }
        for change in changes { broadcast(event: "github", fields: change.fields) }
    }

    private static func githubStatus(_ on: Bool) -> [String: ServiceProtocol.Value] {
        ["id": .string("status"), "state": .string(on ? "on" : "off")]
    }

    // Whether ⏎ on one of this extension's feed events can reach it now. When
    // it can't, the event acts as one without an action: its link, or done.
    func canPerformFeedAction(for id: String) -> Bool {
        running[id] != nil && services[id] == .running
    }

    // The Debug menu's entries, from each manifest's `debug`: the extensions
    // that can take one now (a service while it runs, a view any time), in id order.
    var debugMenus: [(id: String, name: String, entries: [ExtensionManifest.DebugEntry])] {
        manifests
            .filter { !$0.debug.isEmpty && ($0.mode == .view || canPerformFeedAction(for: $0.id)) }
            .sorted { $0.id < $1.id }
            .map { ($0.id, $0.name, $0.debug) }
    }

    // A Debug menu entry chosen: a service is sent its id as an `action` line,
    // a view is run with `--action <id>`. Only ids its manifest declares. False
    // when nothing ran: a view already busy ignores it.
    @discardableResult
    func performDebug(_ entry: String, on id: String) -> Bool {
        guard let manifest = manifest(id), manifest.debug.contains(where: { $0.id == entry }) else { return false }
        if manifest.mode == .view { return perform(action: entry, row: nil, on: id) }
        guard canPerformFeedAction(for: id), let service = running[id] else { return false }
        service.supervisor.perform(action: entry, row: nil)
        return true
    }

    // Sends the action on one of its feed events. False when it isn't running.
    // An event that names a session allows one delivery into it, for a while
    // (DeliveryGate), since this press is the user asking for one; its `link`
    // action opens a link into it instead. `unlink` ends the link before the
    // extension hears of it, so ending one never waits on the extension.
    @discardableResult
    func performFeedAction(_ action: FeedAction, key: String, session: String? = nil, on id: String) -> Bool {
        if action.id == DeliveryGate.unlinkAction { deliveryGate.unlink(extensionID: id, link: key) }
        guard canPerformFeedAction(for: id), let service = running[id] else { return false }
        if let session, action.id == DeliveryGate.linkAction {
            deliveryGate.linked(extensionID: id, link: key, session: session,
                                instance: deliveryTarget(session)?.instance, at: now())
            log(id, "link \(key) opened into \(session)")
        } else if let session, action.id != DeliveryGate.unlinkAction {
            deliveryGate.pressed(extensionID: id, feed: key, session: session,
                                 instance: deliveryTarget(session)?.instance, at: now())
        }
        service.supervisor.perform(feedAction: action.id, key: key)
        return true
    }

    // MARK: - session:deliver

    // A `deliver` from a service granted session:deliver. Refused, with the
    // reason the extension is told, unless the user pressed ⏎ on this very
    // event for this very session, or opened a link into it that is still
    // open, the session is a live Claude Code session
    // with a checked socket, the note fits, and the session isn't being
    // flooded. Then the app frames the note and writes it in.
    private func deliver(_ request: SessionDelivery.Request, generation: Int, from id: String) {
        guard let service = running[id] else { return }
        let refuse = { [weak self] (why: String) in
            self?.log(id, "delivery \(request.id) refused \u{2014} \(why)")
            service.supervisor.answerDelivery(id: request.id, refusal: why, generation: generation)
        }
        let target = deliveryTarget(request.session)
        var linkedUntil: String?
        switch request.via {
        case .press(let feed):
            if let why = deliveryGate.takePress(extensionID: id, feed: feed, session: request.session,
                                                instance: target?.instance, at: now()) {
                return refuse(why)
            }
        case .link(let link):
            // An ended session ends its link, rather than a refused delivery
            // counting as the link in use.
            guard target?.ended == false else {
                deliveryGate.unlink(extensionID: id, link: link)
                return refuse("That session has ended.")
            }
            switch deliveryGate.useLink(extensionID: id, link: link, session: request.session,
                                        instance: target?.instance, at: now()) {
            case .failure(let refusal): return refuse(refusal.reason)
            case .success(let ends): linkedUntil = clockLabel(ends)
            }
        }
        guard let target, !target.ended else {
            return refuse("That session has ended.")
        }
        guard target.agent == "claude" else { return refuse("Only Claude Code sessions can take notes.") }
        guard let socket = target.socket, target.instance != nil else { return refuse("That session can't take notes.") }
        if let why = SessionDelivery.problem(with: request.note) { return refuse(why) }
        var replyTool: String?
        if let reply = request.note.reply {
            guard service.granted.contains(.mcp),
                  service.manifest.mcp.tools.contains(where: { $0.name == reply.tool })
            else { return refuse("The reply tool isn't one of its own MCP tools.") }
            replyTool = ExtensionMCP.toolName(id, reply.tool)
        }
        if let why = deliveryGate.admit(session: request.session, at: now()) { return refuse(why) }
        let name = service.manifest.name
        guard let fence = SessionDelivery.randomHex(6) else { return refuse("Couldn't make the note's fence.") }
        let text = SessionDelivery.frame(request.note, extensionName: name, replyTool: replyTool, fence: fence,
                                         linkedUntil: linkedUntil)
        passNote(text, socket, target.pid) { [weak self] failure in
            guard let self else { return }
            self.onDelivery(DeliveryRecord(extensionID: id, extensionName: name, session: target.label,
                                           title: request.note.title, failure: failure,
                                           throughLink: linkedUntil != nil))
            self.log(id, "delivery \(request.id) into \(target.handle) \(failure.map { "failed \u{2014} \($0)" } ?? "went in")")
            // Answered only to the process that asked: the token for this
            // run of the extension, the generation for this process within it.
            guard self.running[id]?.token == service.token else { return }
            service.supervisor.answerDelivery(id: request.id, refusal: failure, generation: generation)
        }
    }

    // MARK: - MCP

    // The extensions offering MCP tools and events right now: running, and
    // granted mcp. In id order, so the server's tool list is stable.
    var mcpContributions: [(id: String, name: String, mcp: ExtensionMCP)] {
        running.values
            .filter { $0.granted.contains(.mcp) && !$0.manifest.mcp.isEmpty && services[$0.manifest.id] == .running }
            .map { ($0.manifest.id, $0.manifest.name, $0.manifest.mcp) }
            .sorted { $0.0 < $1.0 }
    }

    static let mcpCallTimeout: TimeInterval = 30

    // Routes an MCP client's call to `<id>.<tool>` to that extension. Main
    // thread. Completes with the tool result, or nil when no running extension
    // offers that tool.
    func callMCPTool(_ name: String, arguments: [String: Any], caller: [String: ServiceProtocol.Value],
                     timeout: TimeInterval = ExtensionHost.mcpCallTimeout,
                     complete: @escaping ([String: Any]?) -> Void) {
        let parts = name.split(separator: ".", maxSplits: 1).map(String.init)
        guard parts.count == 2,
              let contribution = mcpContributions.first(where: { $0.id == parts[0] }),
              contribution.mcp.tools.contains(where: { $0.name == parts[1] }),
              let service = running[parts[0]],
              let data = try? JSONSerialization.data(withJSONObject: arguments)
        else { return complete(nil) }
        nextMCPCall += 1
        let callID = nextMCPCall
        mcpCalls[callID] = (parts[0], { complete($0) })
        service.supervisor.callMCP(id: callID, tool: parts[1], arguments: data, caller: caller) { [weak self] accepted in
            guard !accepted else { return }
            self?.toMain { self?.finishMCPCall(callID, MCPProtocol.toolError("\(contribution.name) isn't running.")) }
        }
        toMain { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
                self?.finishMCPCall(callID, MCPProtocol.toolError("\(contribution.name) didn't answer in time."))
            }
        }
    }

    // The extension's answer, as a tool result. Its text and data are its
    // own: the client is told which extension they came from by the tool's
    // name and description.
    private func completeMCPCall(_ callID: Int, from id: String, result: Data, isError: Bool) {
        guard mcpCalls[callID]?.id == id else {
            return log(id, "answered an mcp.call it wasn't asked (\(callID))")
        }
        let value = (try? JSONSerialization.jsonObject(with: result, options: .fragmentsAllowed)) ?? ""
        finishMCPCall(callID, MCPProtocol.toolResult(value, isError: isError))
    }

    private func finishMCPCall(_ callID: Int, _ result: [String: Any]) {
        guard let call = mcpCalls.removeValue(forKey: callID) else { return }
        call.complete(result)
    }

    private func failMCPCalls(for id: String, _ why: String) {
        for (callID, call) in mcpCalls where call.id == id {
            finishMCPCall(callID, MCPProtocol.toolError("The call failed: \(why)."))
        }
    }

    // An app event to every running service granted it.
    func broadcast(event name: String, fields: [String: ServiceProtocol.Value]) {
        running.values.forEach { $0.supervisor.send(event: name, fields: fields) }
    }

    // What a service was given, for its page's "Allowed" line. Empty for a
    // view extension, which nothing passes through.
    func granted(_ id: String) -> [ExtensionCapability] { running[id]?.granted ?? [] }

    // A supervisor state as the Extensions list says it.
    static func stateLabel(_ state: ServiceSupervisor.State?) -> String {
        switch state {
        case .running?:            return "Running"
        case .starting?:           return "Starting"
        case .restarting?:         return "Restarting"
        case .stopping?:           return "Stopping"
        case .broken?:             return "Broken"
        case .stopped?, nil:       return "Stopped"
        }
    }

    // One line for a Settings page: the header badge, then the first row's
    // title and value, from the latest document. What the pane says when it
    // has no document, or when what it has is old.
    static func statusLine(_ pane: Pane) -> String? {
        var parts: [String] = []
        if let document = pane.document {
            if let badge = document.header?.badge?.text { parts.append(badge) }
            if let row = document.rows.first {
                parts.append(row.title)
                if let value = row.value, !value.isEmpty { parts.append(value) }
            } else if let message = document.message, !message.isEmpty {
                parts.append(message)
            }
        }
        if let why = pane.status.message { parts.append(why) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func brokenMessage(_ termination: ServiceSupervisor.Termination) -> String {
        switch termination {
        case .exited, .signalled:
            return "stopped restarting after repeated crashes; last \(termination.message)"
        case .unresponsive:
            return "stopped restarting after repeated crashes; the last one \(termination.message)"
        case .failedToStart, .incompatible:
            return termination.message
        }
    }

    // A command the app refused or couldn't carry out, in the extension's log.
    func logCommand(_ id: String, _ message: String) { log(id, message) }

    private func log(_ id: String, _ message: String) {
        for line in extensionLog.lines(for: id, message, at: now()) { writeLog(line) }
    }
}

// A session a delivery may go into, as the app sees it when one is asked for.
struct DeliveryTarget: Equatable {
    let handle: String
    let pid: Int
    let agent: String
    // How the app names it: the row and the audit line say this, never
    // anything the extension wrote.
    let label: String
    // Checked when the session was polled, and again before the write.
    let socket: String?
    // Claude Code's own id for the session. A press is kept against it as well
    // as the handle, since a handle is only the pid, and a pid can be reused.
    let instance: String?
    let ended: Bool
}

// One delivery that reached the socket, for the audit line.
struct DeliveryRecord: Equatable {
    let extensionID: String
    let extensionName: String
    let session: String
    let title: String
    // Nil when it went in.
    let failure: String?
    // Through a link the user opened, rather than a press on this note.
    var throughLink = false
}
