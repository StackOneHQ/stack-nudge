import AppKit
import SwiftUI

// Hashable is declared rather than synthesised: extensionTab's associated value
// removes the implicit conformance that `nav.mode == x` relies on everywhere.
// What floats on the desktop: the compact pill, the companion, or nothing.
// STACKNUDGE_FLOATING_WIDGET holds it. The two keys it replaced still decide
// it on a config that predates it.
enum FloatingWidget: String, CaseIterable {
    case pill, companion, off

    var label: String {
        switch self {
        case .pill:      return "Pill"
        case .companion: return "Companion"
        case .off:       return "Off"
        }
    }

    // The new key wins. Without it: companion on is companion, else the old
    // widget key (on unless set false) is pill, else off.
    static func resolve(_ config: [String: String]) -> FloatingWidget {
        if let saved = FloatingWidget(rawValue: config["STACKNUDGE_FLOATING_WIDGET"] ?? "") {
            return saved
        }
        if ConfigFile.bool(config, "STACKNUDGE_COMPANION", default: false) { return .companion }
        return ConfigFile.bool(config, "STACKNUDGE_COMPACT_MODE", default: true) ? .pill : .off
    }
}

// Which button of the post-update screen has the keyboard.
enum PostUpdateFocus: Equatable {
    case turnOn, gotIt

    var other: PostUpdateFocus { self == .turnOn ? .gotIt : .turnOn }
}

enum PanelMode: Hashable {
    case events
    case sessions
    case usage
    case outcomes
    // Your open PRs and reviews waiting on you; shown while GitHub activity is on.
    case prs
    // A tab contributed by an installed extension, keyed by its id.
    case extensionTab(String)
    case settings
    case phrases
    // Which grants StackNudge has. A sub-page of Settings, also opened from the
    // setup screen; permissionsReturnMode says which one ← goes back to.
    case permissions
    // The extension browser. Absent from orderedTabs like .phrases: it is a
    // sub-page of Settings, not a tab.
    case extensions
    // Settings → Extensions → Other catalogues: the extra repositories and folders the
    // browser reads. Another sub-page of Settings.
    case extensionSources
    // Confirmation step after the user clicks the "Update available" row.
    // Shows release notes (when available) + Cancel / Update Now buttons.
    case updateConfirm
    // Live install progress driven by Updater. Replaces the panel content
    // until the install completes or fails — at which point the panel is
    // typically pkilled and respawned by launchd, so this mode is short
    // lived in the happy path.
    case updating
    // Welcome-style "what shipped" view shown automatically on first launch
    // after a successful update. Driven by the status file the runner wrote
    // before the previous instance died.
    case postUpdate
    // First-launch wizard shown when Bootstrap.isInstalled() returns false.
    // User picks which detected agents to wire up; Install runs Bootstrap.install.
    case bootstrap
    // Two-step uninstall reachable from Settings → "Uninstall stack-nudge…".
    // Confirmation alert, then progress, then app quits.
    case uninstall
}

// The two panes of the Outcomes tab, carousel-ordered: the Insights aggregate,
// then the per-ticket list.
enum OutcomesPane {
    case overview
    case tickets
}

// Action callbacks the controller wires into nav so settings rows like
// "Check permissions" / "Open config" / "Quit" can fire effects without the
// SwiftUI view needing to know about windows or app-level state.
enum UpdateCheckStatus: Equatable {
    case idle
    case checking
    case upToDate
    case updateAvailable
    case failed
}

enum CompactCorner: String, CaseIterable {
    case topLeft = "tl"
    case topRight = "tr"
    case bottomLeft = "bl"
    case bottomRight = "br"

    var label: String {
        switch self {
        case .topLeft:     return "Top left"
        case .topRight:    return "Top right"
        case .bottomLeft:  return "Bottom left"
        case .bottomRight: return "Bottom right"
        }
    }
}

enum CompactContent: String, CaseIterable {
    case sessions
    case usage

    var label: String {
        switch self {
        case .sessions: return "Sessions"
        case .usage:    return "Usage"
        }
    }
}

enum MascotKind: String, CaseIterable {
    case robot
    case cat
    case eye
    case ghost

    var label: String {
        switch self {
        case .robot: return "Robot"
        case .cat:   return "Cat"
        case .eye:   return "Sentinel"
        case .ghost: return "Ghost"
        }
    }
}

// How the StackNudge mark is drawn in the menu bar: brand green, or as a
// template image, which macOS draws white or black to match the icons around it.
enum MenuBarIconStyle: String, CaseIterable {
    case color
    case monochrome

    static let configKey = "STACKNUDGE_MENU_BAR_ICON"

    var label: String {
        switch self {
        case .color:      return "Green"
        case .monochrome: return "Match menu bar"
        }
    }
}

// Pill accent color preset. Drives the cyan-tinted surfaces in CompactView
// (pill border at <75% utilization, gauge tracks, gauge fill under 50%,
// mascot accents, inner-glow halo, spinner dot, sweat-drop). Urgency
// colors (.orange ≥75%, .red ≥90%) and the gauge's .yellow 50–75% band
// are deliberately untouched — they are semantic, not aesthetic.
//
// Orange and yellow are excluded from the palette because they collide
// with the urgency bands and would muddy the at-a-glance read.
enum AccentTheme: String, CaseIterable {
    case cyan
    case violet
    case mint
    case rose
    case system

    var label: String {
        switch self {
        case .cyan:   return "Cyan"
        case .violet: return "Violet"
        case .mint:   return "Mint"
        case .rose:   return "Rose"
        case .system: return "System"
        }
    }

    var color: Color {
        switch self {
        case .cyan:   return Color(red: 0.40, green: 0.85, blue: 1.00)
        case .violet: return Color(red: 0.72, green: 0.55, blue: 1.00)
        case .mint:   return Color(red: 0.50, green: 0.95, blue: 0.78)
        case .rose:   return Color(red: 1.00, green: 0.55, blue: 0.78)
        case .system: return Color.accentColor
        }
    }
}

// In-panel GitHub device-flow sign-in state. `awaitingApproval` carries the
// one-time code + verification URL to show while we poll in the background.
enum GithubSignIn: Equatable {
    case idle
    case requesting
    case awaitingApproval(userCode: String, verificationURI: String)
    case failed(String)
}

// Every Settings row, as a stable identity rather than a numeric index. The
// ordered list (PanelNav.settingsRows) is the single source of truth for both
// rendering and keyboard nav, so adding/removing/reordering a row is a one-line
// change with no renumbering — and the applyCycle switch over this is
// exhaustive, so the compiler flags any row left unhandled.
enum EventsPane: String, CaseIterable {
    case live, history
}


// CaseIterable so a row can't be dropped when categories are reshuffled — the
// completeness test enumerates this.
enum SettingsRow: Hashable {
    // One slot per button in the agent-reconciliation banner, so both are
    // keyboard-reachable rather than mouse-only.
    case wireAgents, dismissAgents
    case permissions, update, hotkey
    // Installed extensions with a newer version published: pinned like
    // `update`, and opens the browser, which lists updates first.
    case extensionUpdates
    case banner, muteWhenFocused, mute, muteDuration, remindUnanswered, stalledSessions,
         tabTitleNames, pinPanel, keepOpenWhenEmpty, launchAtLogin
    case floatingWidget, snapToCorners, widgetCorner, widgetOpacity, widgetContent, mascot, theme, menuBarIcon
    case companionTurnOn, companionSize, companionOutfit, companionBadge, companionPreviewPose, companionResetPosition
    case eventHistory, clearHistory
    case slackPaste, slackIdentity, slackTest
    case slackEnabled, slackIdle, slackDetail, slackStop
    case soundEnabled, agentDoneSound, permissionSound
    case voiceEnabled, voice, voiceSpeed, speakHotkey, downloadVoiceModel
    case quotaTracking, quotaAlerts, alertThreshold, pollFrequency, contextAlert, showRemaining
    case piApiBudget, piLocalBudget
    case awayLock
    case extensionActions
    case githubLinks, githubActivity, teamReviews, hideShipped, connectGithub, disconnectGithub
    case historyPerSession
    case editPhrases, checkPermissions, openConfig, releaseNotes, updateChannel, checkUpdates, uninstall, quit
    // The local MCP server (docs/design/local-mcp.md): the door to the page of
    // clients it can be added to, and whether clients may change settings.
    case mcpSetupClients, mcpWrites
    // One per client on that page, drawn as a card with a tick once the
    // client has stack-nudge.
    case mcpClient(MCPClient)
    case browseExtensions, extensionSources
    case openRepo
    // One per built-in integration on the Integrations list, drawn as a card
    // like an installed extension's, which → or ⏎ opens.
    case integration(Integration)
    // One per installed extension, rendered as a card rather than a label/value
    // row. The associated value is what costs the synthesised CaseIterable
    // below; every `switch` over SettingsRow stays exhaustive, which is what
    // actually keeps a new row from being forgotten.
    case installedExtension(String)
    // One per config key on an extension's own Settings page: the
    // extension's id, then the key. Drawn as the control its type asks for.
    case extensionSetting(String, String)
    // Whether this extension's urgent badge also shows beside the menu bar
    // icon. The app's setting, on the page of any extension with a glance.
    case extensionMenuBar(String)
    // The action rows at the foot of an extension's page.
    case extensionUpdate(String)
    case extensionRemove(String)
}

// Hand-written because `installedExtension` carries a value. The representative
// entry is the point: dropping it would leave testEverySettingsRowHasAHome
// iterating only the static cases, so the one row that can be forgotten in
// `activate()` — the switch with a `default:` — would be the one the guard
// stopped covering. A guard that looks right and does nothing is the failure
// this codebase keeps producing.
extension SettingsRow: CaseIterable {

    static let representativeExtensionID = "derby"
    static let representativeConfigKey = "STACKNUDGE_EXT_DERBY_ORG"

    static var allCases: [SettingsRow] {
        staticCases + [.installedExtension(representativeExtensionID),
                       .extensionSetting(representativeExtensionID, representativeConfigKey),
                       .extensionMenuBar(representativeExtensionID),
                       .extensionUpdate(representativeExtensionID),
                       .extensionRemove(representativeExtensionID)]
    }

    private static let staticCases: [SettingsRow] = [
        .wireAgents, .dismissAgents,
        .permissions, .update, .extensionUpdates, .hotkey,
        .banner, .muteWhenFocused, .mute, .muteDuration, .remindUnanswered,
        .stalledSessions, .tabTitleNames, .pinPanel, .keepOpenWhenEmpty, .launchAtLogin,
        .floatingWidget, .snapToCorners, .widgetCorner, .widgetOpacity, .widgetContent,
        .mascot, .theme, .menuBarIcon,
        .companionTurnOn, .companionSize, .companionOutfit, .companionBadge, .companionPreviewPose, .companionResetPosition,
        .eventHistory, .clearHistory,
        .slackPaste, .slackIdentity, .slackTest,
        .slackEnabled, .slackIdle, .slackDetail, .slackStop,
        .soundEnabled, .agentDoneSound, .permissionSound,
        .voiceEnabled, .voice, .voiceSpeed, .speakHotkey, .downloadVoiceModel,
        .quotaTracking, .quotaAlerts, .alertThreshold, .pollFrequency,
        .contextAlert, .showRemaining, .piApiBudget, .piLocalBudget,
        .awayLock, .extensionActions,
        .githubLinks, .githubActivity, .teamReviews, .hideShipped, .connectGithub, .disconnectGithub,
        .historyPerSession,
        .editPhrases, .checkPermissions, .openConfig, .releaseNotes,
        .updateChannel, .checkUpdates, .uninstall, .quit,
        .mcpSetupClients, .mcpWrites,
        .browseExtensions, .extensionSources, .openRepo,
    ] + Integration.allCases.map { .integration($0) } + MCPClient.allCases.map { .mcpClient($0) }
}

struct SettingsActions {
    let checkPermissions: () -> Void
    let openConfig:       () -> Void
    let editPhrases:      () -> Void
    let browseExtensions: () -> Void
    let openExtensionSources: () -> Void
    let openExtension:     (String) -> Void
    let openReleaseNotes: () -> Void
    let checkForUpdates:  () -> Void
    let beginUpdate:      () -> Void
    let runUpdate:        () -> Void
    let beginUninstall:   () -> Void
    let runUninstall:     () -> Void
    let runBootstrap:     () -> Void
    let quit:             () -> Void
    // Compact widget callbacks — wired by PanelController so the window
    // resize happens synchronously before SwiftUI re-renders.
    let expandFromCompact: () -> Void
    let exitCompactMode:   () -> Void
    // Timed global mute — muteFor takes a duration in minutes. Both are wired
    // by PanelController, which owns the expiry timer and the menu-bar badge.
    let muteFor:             (Int) -> Void
    let resumeNotifications: () -> Void
    // Companion: forget the saved position and re-place the character.
    let resetCompanionPosition: () -> Void
    // Event history: attach/detach the durable log when the toggle flips, and
    // wipe the file from the Settings action row.
    let applyEventHistorySetting: () -> Void
    let clearEventHistory:        () -> Void
    // Slack setup: read the clipboard, re-run identity discovery, send a test DM.
    let pasteSlackSetup:  () -> Void
    let detectSlackUser:  () -> Void
    let sendSlackTest:    () -> Void
}

// Owns the panel's navigation state plus the live values the Settings page
// renders and mutates. Lives outside Settings.swift because the navigation
// model (mode, selected row, hotkey state) is read across all pages — only
// the settings field set is settings-page-specific.
final class PanelNav: ObservableObject {

    // Repo URL, shared by the About row's label and the action behind it so the
    // link can't say one thing and open another.
    static let repositoryURL = "https://github.com/StackOneHQ/stack-nudge"

    @Published var mode: PanelMode = .events {
        // Leaving Settings drops a half-typed value on an extension's page, so
        // the next visit shows what's saved rather than the last visit's edit.
        // Done here rather than at each way out because the mode also changes
        // when a tab is picked and when the panel reopens on a different tab.
        didSet {
            if mode != .settings, extensionTextEdit != nil { cancelExtensionTextEdit() }
            // An armed Clear all doesn't survive leaving the page: coming back
            // and pressing C must ask again, not clear.
            if mode != .events { chipsFocused = false; confirmingClear = false }
            guard mode != oldValue else { return }
            modeJustChanged = true
            dropUpdateConfirmationIfLeft()
            modeJustChanged = false
        }
    }
    @Published var selectedSettingIndex: Int = 0 {
        didSet {
            // A re-anchor can move the index without moving off the row.
            if selectedRow != anchoredSettingRow { pickingValue = false }
            anchoredSettingRow = selectedRow
            dropUpdateConfirmationIfLeft()
        }
    }

    // What the selection is actually *on*, remembered so it can survive the row
    // list changing underneath it. The index alone cannot: the attention rows
    // sit in front of the category's, and their count moves at runtime — the
    // update check is a repeating timer and the permissions probe is async — so
    // an index parked at the boundary silently slides onto a banner row the
    // pane isn't even showing in that position. Enter there runs the updater,
    // or rewrites every detected agent's hook config.
    private var anchoredSettingRow: SettingsRow?

    @Published var hotkeyDisplay:   String = "cmd+opt+n"
    @Published var recordingHotkey: Bool = false
    @Published var hotkeyError:     String?
    @Published var speakHotkeyDisplay:   String = "cmd+opt+s"
    @Published var recordingSpeakHotkey: Bool = false
    @Published var speakHotkeyError:     String?
    @Published var bannerEnabled:   Bool = true
    @Published var soundEnabled:    Bool = true
    @Published var voiceEnabled:    Bool = false
    @Published var muteWhenFocused: Bool = true
    // Opt-in: let a terminal tab title name a session when nothing stronger has.
    // Off by default because the title is not evidence a human chose it — see
    // SessionLabel — and because it feeds notifications too, where a wrong name
    // is read once and can't be corrected.
    @Published var tabTitleNames:   Bool = false
    // Timed global mute. When `muteUntil` is a future date, PanelController
    // suppresses ALL banner/sound/voice output (permission prompts included)
    // until it passes, then auto-lifts. Deliberately transient — never read
    // in loadFromConfig and never written to disk, so it resets on relaunch.
    // `muteTick` is bumped by PanelController's 30s countdown timer purely to
    // re-render the tab-strip/pill countdown while muted (the SwiftUI views
    // reference it so a value-less change still refreshes them).
    @Published var muteUntil: Date?
    @Published var muteTick: Int = 0
    // Persistent default duration (minutes) the bell button and menu use.
    @Published var muteDurationMinutes: Int = 30
    static let muteDurationOptions: [Int] = [15, 30, 60, 120]
    var isMuted: Bool {
        guard let until = muteUntil else { return false }
        return until > Date()
    }
    // Set while the mute came from an MCP client: that mute never holds a
    // permission prompt, or an agent could silence what it's asking you.
    @Published var muteSparesPrompts = false

    // Whether a mute silences this event's interruptions.
    func mutes(_ event: NudgeEvent) -> Bool {
        isMuted && !(muteSparesPrompts && event.kind == .permission && !event.isFeed)
    }

    // STACKNUDGE_MCP_WRITES: whether MCP clients may change settings. On by
    // default: a client only reaches the server once you add it.
    @Published var mcpWritesEnabled = true
    // "14m" style remainder for the menu-bar badge, tab-strip bell, and menu.
    static func muteRemainingLabel(until: Date) -> String {
        let mins = Int(ceil(max(0, until.timeIntervalSinceNow) / 60))
        return "\(mins)m"
    }
    @Published var panelPinned:     Bool = true
    // When true, clearing the last event leaves the panel open instead of
    // auto-hiding (STACKNUDGE_KEEP_OPEN_WHEN_EMPTY). Default off = prior behaviour.
    @Published var keepOpenWhenEmpty: Bool = false
    @Published var launchAtLogin:   Bool = true
    @Published var soundStop:       String = "Glass"
    @Published var soundPermission: String = "Ping"
    @Published var voice:           String = "af_aoede"
    @Published var voiceSpeed:      Double = 1.1
    @Published var voicesAvailable: [String] = []
    @Published var voicesLoading:   Bool = true
    // Kokoro voice model is fetched on first synthesis (~325 MB to
    // ~/.cache/huggingface/). UI hides Voice + Speed rows behind a
    // "Download voice model" action until the cache directory appears.
    @Published var voiceModelCached:      Bool    = false
    @Published var voiceModelDownloading: Bool    = false
    @Published var voiceModelProgress:    Double  = 0  // 0…1; -1 = indeterminate
    @Published var voiceModelError:       String?
    private var voiceModelDownloadProcess: Process?
    // The latest release tag from GitHub when newer than this bundle's
    // CFBundleShortVersionString — nil otherwise. Drives both the Settings
    // tab dot badge and the conditional "Update available" row at the top
    // of the Settings list. Populated by UpdateChecker.
    @Published var updateAvailable: String? {
        didSet { if oldValue != updateAvailable { reanchorSettingSelection() } }
    }
    // Runtime permissions (Accessibility / Automation / Notifications) that
    // aren't granted yet — empty means all set. Drives the orange dot on the
    // Settings tab and the "Permissions needed" banner pinned above the
    // Settings sections. Both denied and not-yet-determined count as missing:
    // the app can't fully function without the grant either way. Refreshed on
    // launch and every Settings.onAppear (see refreshPermissions) so granting
    // a permission and coming back clears it. Populated by refreshPermissions.
    @Published var missingPermissions: [SettingsPane] = [] {
        didSet { if oldValue != missingPermissions { reanchorSettingSelection() } }
    }
    // Release notes body (markdown) for the available update — shown in the
    // confirmation step. nil before notes have loaded or when fetch failed
    // (e.g. private repo without auth).
    @Published var updateReleaseNotes: String?
    // Live updater state. updaterPhase advances as install.sh emits STAGE
    // markers; updaterLog accumulates the raw install output UpdatingView
    // shows under the progress bar.
    @Published var updaterPhase: UpdatePhase = .idle
    @Published var updaterLog: String = ""
    // Post-update screen state. Populated on launch when the status file
    // from a previous in-flight update is found; drives the welcome-style
    // PostUpdateView (mode = .postUpdate). Cleared on dismiss.
    @Published var postUpdateVersion: String?
    @Published var postUpdateNotes:   String?
    @Published var postUpdateFocus:   PostUpdateFocus = .gotIt

    // Leaving the update screen. A widget user goes back to the pill: the
    // screen expanded it to show itself, not because they asked for the panel.
    func dismissPostUpdate() {
        postUpdateVersion = nil
        postUpdateNotes = nil
        mode = .events
        if compactMode { compactExpanded = false }
    }
    // Latest quota snapshot from `claude /usage`. Driven by the CLI probe
    // poller in PanelController. nil before the first probe completes, or
    // when the probe failed (no `claude` on PATH, not signed in, parse error).
    @Published var quota:            QuotaSnapshot? { didSet { widgetQuotaCache = nil } }
    // Claude logins other than the default one, in the order they were found
    // (ClaudeConfigDirs), and the latest snapshot for each by config dir. Each
    // gets its own row straight after the default Claude one.
    @Published var claudeLogins:      [ClaudeLogin] = [] { didSet { widgetQuotaCache = nil } }
    // Who the default login is, read with the others' (see AccountInfo).
    @Published var claudeDefaultInfo: AccountInfo?
    @Published var claudeLoginQuotas: [String: QuotaSnapshot] = [:] { didSet { widgetQuotaCache = nil } }
    // Any client's quota — all three stamp it — so "Updated Xm ago" describes the
    // pane as a whole.
    @Published var quotaLastUpdated: Date?
    // The Claude probe alone. Codex and Antigravity are local reads that succeed
    // on every tick, so they keep the shared timestamp looking fresh while the
    // `claude` shell-out is failing; the sync-on-open check needs this one.
    @Published var quotaClaudeLastUpdated: Date?

    // When each client last refreshed successfully. quotaLastUpdated is stamped
    // by whichever client succeeded, so on its own it reported another client's
    // freshness: a failing Claude read "Updated 12s ago" because Codex had just
    // polled, next to the error saying it hadn't refreshed.
    @Published var quotaUpdatedAt: [UsageClient: Date] = [:]
    // True while a probe is in-flight. Set by PanelController around the
    // fetch call so the UI can swap the footer status to "Syncing…".
    @Published var quotaSyncing:     Bool = false
    // Per-client probe failure, keyed by the client that produced it. Set when a
    // client's probe ran but couldn't return a usable snapshot; cleared on that
    // client's next success. Rendered inline on that client's own Usage detail
    // pane, so the message names whichever client is actually failing rather than
    // always implicating Claude. A client with an error but no snapshot to fall
    // back on still lists itself (see availableUsageClients) so the note has
    // somewhere to render instead of falling through to the tab's empty state.
    // Invalidates widgetQuotaCache like the snapshots do: it feeds
    // availableUsageClients, so a change here can move the selected client out
    // from under a cached pill even when no snapshot changed.
    @Published var quotaErrors:      [UsageClient: String] = [:] { didSet { widgetQuotaCache = nil } }
    // Set when the event socket failed to bind at startup — the panel is then
    // deaf to every agent notification. Drives the banner at the top of the
    // Events tab so the failure isn't silent. Cleared when the socket binds.
    @Published var listenerError:    String?
    // Per-Claude-session context-window stats. Keyed by Claude's
    // session_id UUID (NudgeEvent.claudeSessionID), populated by
    // PanelController whenever an event arrives with a transcript_path.
    // Sessions.swift renders entries from this map alongside matched
    // sessions in the Sessions tab.
    @Published var claudeSessionStats: [String: TranscriptStats] = [:]
    // Agents without a per-pid session sidecar (Codex) learn their transcript
    // (session id + path) from the first hook event; we cache it by agent PID
    // so the Sessions/Compact views can resolve stats by PID instead of
    // scanning the prunable event list, and so the poll refresh can re-read it.
    @Published var transcriptRefByPID: [Int: TranscriptRef] = [:]
    // Codex (ChatGPT-plan) rate limits for the Usage tab, populated by
    // CodexQuotaProbe — the Codex analogue of `quota` above.
    @Published var codexQuota: CodexQuotaSnapshot? { didSet { widgetQuotaCache = nil } }
    // Who the default Codex login is, from the same app-server exchange.
    @Published var codexDefaultInfo: AccountInfo?
    // Codex logins other than the default one (CodexHomes) and the latest
    // snapshot for each by CODEX_HOME, as claudeLogins are for Claude.
    @Published var codexLogins:      [CodexLogin] = [] { didSet { widgetQuotaCache = nil } }
    @Published var codexLoginQuotas: [String: CodexQuotaSnapshot] = [:] { didSet { widgetQuotaCache = nil } }
    // Antigravity (agy) usage from the running CLI's loopback RPC, populated by
    // AntigravityUsageProbe — the agy analogue of `quota`/`codexQuota`.
    @Published var antigravityQuota: AntigravityQuotaSnapshot? { didSet { widgetQuotaCache = nil } }
    // Pi's self-imposed budget, populated by PiUsageProbe from pi's own
    // transcripts. Not a provider quota — see PiBudget.
    @Published var piQuota: PiQuotaSnapshot? { didSet { widgetQuotaCache = nil } }
    @Published var piApiBudgetDaily: Int = PiBudget.apiDailyDefault
    @Published var piLocalBudgetDaily: Int = PiBudget.localDailyDefault

    var piBudget: PiBudget {
        PiBudget(apiDaily: piApiBudgetDaily, localDaily: piLocalBudgetDaily)
    }
    // Which window the pi page shows; W toggles it. In-memory, like usageWindow.
    @Published var piWindow: PiWindow = .today

    func cyclePiWindow() {
        let windows = PiWindow.allCases
        let index = windows.firstIndex(of: piWindow) ?? 0
        piWindow = windows[(index + 1) % windows.count]
    }

    // Wired by PanelController to re-read pi's usage. Fired on a budget change
    // so the Usage tab isn't left on the old denominator until the next poll.
    var refreshPiBudget: (() -> Void)?

    func setPiBudget(apiDaily: Int, localDaily: Int) {
        piApiBudgetDaily = apiDaily
        piLocalBudgetDaily = localDaily
        refreshPiBudget?()
    }

    // nil clears the row rather than holding the last snapshot. pi is read from
    // local disk, so there's no dropped tick to ride out: nil means no usage in
    // either window, or both lanes budgeted off.
    func applyPiSnapshot(_ snapshot: PiQuotaSnapshot?) {
        piQuota = snapshot
        guard snapshot != nil else { return }
        quotaLastUpdated = Date()
        quotaUpdatedAt[.pi] = Date()
    }

    static func stepBudget(_ current: Int, forward: Bool) -> Int {
        let list = PiBudget.dailyOptions
        let index = list.firstIndex(of: current) ?? 0
        return list[forward ? (index + 1) % list.count : (index - 1 + list.count) % list.count]
    }
    // Bumped by PanelController after a handoff is upserted into the ledger so
    // the Tickets tab (OutcomesView) and its tab-strip count re-read the
    // in-memory HandoffLedger and reflect the new session live. The ledger
    // isn't itself observable; this is the single change-signal that drives it.
    @Published var handoffsRevision: Int = 0 { didSet { cachedOutcomeGroups = nil } }
    // The stores behind Outcomes and session mutes. Swappable for the screenshot
    // renderer's fixtures, and lazy so a fixture's replacement is the only one
    // opened: opening the real ledger prunes it on disk.
    lazy var handoffLedger: HandoffLedger = .shared
    lazy var sessionPersistence: SessionPersistence = .shared
    // Trailing window the Insights tab summarises over. Cycled by `W`; the view
    // recomputes the (cheap, in-memory) rollup whenever this or the outcome maps
    // change, so no separate cache is needed.
    // Which pane of the Outcomes tab is showing. The tab lands on .overview (the
    // Insights aggregate); → carousels into .tickets (the per-ticket list), ←
    // back. Reset to .overview each time the tab opens (see OutcomesTabView).
    @Published var outcomesPane: OutcomesPane = .overview

    @Published var insightsWindow: InsightsWindow = .week
    func cycleInsightsWindow() {
        let all = InsightsWindow.allCases
        guard let idx = all.firstIndex(of: insightsWindow) else { return }
        insightsWindow = all[(idx + 1) % all.count]
    }
    // The current Insights rollup. Computed here (not only in the view) so it's
    // a single source the view reads.
    func insightsSummary() -> InsightsSummary {
        Insights.summarize(
            records: handoffLedger.all(),
            outcomeByBranch: outcomeByBranch,
            pullRequestByBranch: pullRequestByBranch,
            now: Date(),
            window: insightsWindow.seconds)
    }

    // Open a top-ticket row (on click): its tracker link when it's a ticket and
    // STACKNUDGE_TICKET_URL is set, else its PR. Mirrors activateSelectedOutcome.
    func openInsightTicket(_ ticket: TicketSpend) {
        if ticket.isTicket,
           let template = ConfigFile.read()["STACKNUDGE_TICKET_URL"], template.contains("{key}"),
           let url = URL(string: template.replacingOccurrences(of: "{key}", with: ticket.label)) {
            NSWorkspace.shared.open(url)
            return
        }
        if let prURL = ticket.prURL, let url = URL(string: prURL) { NSWorkspace.shared.open(url) }
    }
    // Memoized grouping of the ledger (the expensive part: regex ticket
    // attribution + branch breakdown + sorts). Invalidated only when the ledger
    // changes (handoffsRevision) — NOT on selection moves, so holding ↑/↓ on the
    // Tickets tab doesn't re-derive every keystroke. The hideShipped filter is
    // applied per call on top, since it reads live outcome/PR state.
    private var cachedOutcomeGroups: [TicketGroup]?
    // Derived "did it ship?" status per repo+branch, computed off-main by
    // PanelController's outcome pass and read by the Tickets tab. Keyed by
    // `outcomeKey(repoRoot, branch)`. Empty until the first pass completes.
    @Published var outcomeByBranch: [String: OutcomeStatus] = [:]
    // Wired by PanelController; OutcomesView calls it on appear to recompute
    // outcomes for the branches in the ledger. Kept as a closure so the view
    // doesn't need to know about git/process work.
    var refreshOutcomes: (() -> Void)?
    // Opt-in GitHub PR/CI state per repo+branch (STACKNUDGE_GITHUB), fetched via
    // `gh` by PanelController and read by the Tickets tab. Supersedes the local
    // outcome when present — a PR reporting MERGED closes the squash gap. Keyed
    // by `outcomeKey`. Empty when the feature is off or `gh` is absent.
    @Published var pullRequestByBranch: [String: PullRequestInfo] = [:]
    // Rate-limited: safe to call on every appearance of the tab, may be deferred.
    var refreshPullRequests: (() -> Void)?
    // Same fetch, bypassing the rate limit. For explicit user actions only.
    var refreshPullRequestsNow: (() -> Void)?
    // Mirror of STACKNUDGE_GITHUB; gates the PR fetch. Off by default — local
    // git tracking stays fully functional without a GitHub token.
    @Published var githubLinkingEnabled: Bool = false
    // Activity on your PRs and requests for your review, as feed events
    // (STACKNUDGE_GITHUB_ACTIVITY). Needs the same GitHub sign-in.
    @Published var githubActivityEnabled: Bool = false
    // STACKNUDGE_GITHUB_USE_GH, and whether the gh login is what's in use.
    // The second is only ever known once a GitHub feature is on: see
    // refreshGitHubCLILogin.
    @Published var githubUseGH = true
    @Published var githubUsesCLILogin = false
    // `gh auth status` and the queues it runs across, injectable so a test can
    // answer it without spawning gh.
    var checkGitHubCLILogin: () -> Bool = { GitHubCLI.isLoggedIn() }
    var runOffMain: (@escaping () -> Void) -> Void = { DispatchQueue.global(qos: .utility).async(execute: $0) }
    var runOnMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }
    // The PRs tab's data: the latest poll's snapshot and whose it is.
    @Published var pullRequestSnapshot: GitHubFeed.Snapshot?
    @Published var pullRequestLogin: String?
    @Published var prSelectedIndex = 0

    // The PRs tab lists reviews asked of your teams too, unless this is off
    // (STACKNUDGE_GITHUB_TEAM_REVIEWS). Events only ever take direct requests.
    @Published var githubTeamReviews: Bool = true

    var pullRequestRows: [PRRow] {
        pullRequestSnapshot.map { PRRows.rows($0, login: pullRequestLogin, teamReviews: githubTeamReviews) } ?? []
    }

    func movePullRequestSelection(_ delta: Int) {
        let count = pullRequestRows.count
        guard count > 0 else { return }
        prSelectedIndex = max(0, min(count - 1, prSelectedIndex + delta))
    }

    func jumpPullRequestSelection(toLast: Bool) {
        prSelectedIndex = toLast ? max(0, pullRequestRows.count - 1) : 0
    }

    func openSelectedPullRequest() {
        let rows = pullRequestRows
        guard rows.indices.contains(prSelectedIndex), let url = rows[prSelectedIndex].url else { return }
        NSWorkspace.shared.open(url)
    }
    // STACKNUDGE_HIDE_SHIPPED — drop groups whose PR reads merged so the tab
    // focuses on in-flight work. Needs GitHub linking to know "merged".
    @Published var hideShippedTickets: Bool = false
    // True when a GitHub token is stored (signed in). Drives whether the Tickets
    // tab shows PR chips or the "Connect GitHub" card. Set from the Keychain on
    // load and after the device flow completes.
    //
    // It also swaps the GitHub page's Connect row for Disconnect in the same
    // place, so a sign-in finishing under a selected Connect row would leave
    // the next ⏎, pressed to copy the code again, signing straight back out.
    // The re-anchor moves the selection off the row that went.
    @Published var githubSignedIn: Bool = false {
        didSet { if githubSignedIn != oldValue { settingsLayoutChanged() } }
    }
    // Live device-flow state for the in-panel "Connect GitHub" card.
    @Published var githubSignIn: GithubSignIn = .idle
    // Set when a new sign-in's token didn't save and the older one is still in
    // use. The card is gone by then (still signed in), so Settings shows it.
    @Published var githubSignInNote: String?
    // Wired by PanelController — start/cancel the device-flow sign-in.
    var startGithubSignIn:  (() -> Void)?
    var cancelGithubSignIn: (() -> Void)?
    // Stop events that reached us but produced no ledger row, counted by reason
    // (PanelController.captureHandoff). Lets the Tickets empty state say which
    // link in the chain broke instead of implying no work has happened: the
    // difference between "you haven't finished a turn yet" and "every turn was
    // dropped because the hook payload is missing a session id".
    @Published var handoffDrops: [HandoffDropReason: Int] = [:]

    static func outcomeKey(_ repoRoot: String?, _ branch: String?) -> String {
        "\(repoRoot ?? "")\n\(branch ?? "")"
    }

    // Tickets-tab keyboard selection (↑/↓ move, Enter/→ opens the row's link),
    // mirroring the Usage tab. Indexes a flat list of rows in render order:
    // each group header, then its branch sub-rows (ticket groups only).
    @Published var outcomeSelectedIndex: Int = 0

    // The groups the Tickets tab renders, after the hide-shipped filter. Single
    // source of truth so the view and the keyboard indexing never disagree.
    func visibleOutcomeGroups() -> [TicketGroup] {
        let groups = allOutcomeGroups()
        guard hideShippedTickets else { return groups }
        return groups.filter { !isShipped($0) }
    }

    // Every group in the ledger, filter aside, as against the tab-strip badge's
    // `visibleOutcomeGroups().count`. The empty state reads this to tell "nothing
    // was ever recorded" from "hide-shipped removed them all".
    func totalOutcomeGroupCount() -> Int {
        allOutcomeGroups().count
    }

    private func allOutcomeGroups() -> [TicketGroup] {
        if let cached = cachedOutcomeGroups { return cached }
        let groups = OutcomesView.groups(from: handoffLedger.all())
        cachedOutcomeGroups = groups
        return groups
    }

    // "Shipped" = every branch in the group reads merged (PR state preferred,
    // else the local outcome). Empty groups aren't shipped.
    func isShipped(_ group: TicketGroup) -> Bool {
        !group.branches.isEmpty && group.branches.allSatisfy {
            let key = Self.outcomeKey($0.repoRoot, $0.branch)
            if let pr = pullRequestByBranch[key] { return pr.state == .merged }
            return outcomeByBranch[key] == .merged
        }
    }

    // Row count for clamping — header + branch sub-rows for every group, same
    // order the view renders. No config/network, so cheap to call per keystroke.
    func outcomeRowCount() -> Int {
        visibleOutcomeGroups().reduce(0) { total, group in
            total + 1 + group.branches.count
        }
    }

    func moveOutcomeSelection(_ delta: Int) {
        let count = outcomeRowCount()
        guard count > 0 else { return }
        outcomeSelectedIndex = min(max(0, outcomeSelectedIndex + delta), count - 1)
    }
    // ⌘↑/↓ — jump to the first / last Tickets row.
    func jumpOutcomeSelection(toLast: Bool) {
        let count = outcomeRowCount()
        guard count > 0 else { return }
        outcomeSelectedIndex = toLast ? count - 1 : 0
    }

    // Open the selected row's link: a ticket header → its tracker URL
    // (STACKNUDGE_TICKET_URL); a branch sub-row → its PR. Repo headers don't
    // link anywhere (no single PR for a repo) — their branches carry the links.
    func activateSelectedOutcome() {
        let template = ConfigFile.read()["STACKNUDGE_TICKET_URL"]
        var urls: [String?] = []
        for group in visibleOutcomeGroups() {
            urls.append(headerURL(group, template: template))
            for branch in group.branches {
                urls.append(pullRequestByBranch[Self.outcomeKey(branch.repoRoot, branch.branch)]?.url)
            }
        }
        guard !urls.isEmpty else { return }
        let index = min(max(0, outcomeSelectedIndex), urls.count - 1)
        if let url = urls[index], let target = URL(string: url) {
            NSWorkspace.shared.open(target)
        }
    }

    private func headerURL(_ group: TicketGroup, template: String?) -> String? {
        guard group.isTicket, let template, template.contains("{key}") else { return nil }
        return template.replacingOccurrences(of: "{key}", with: group.label)
    }

    // Remove the selected row's records: a group header (ticket or repo) drops
    // the whole group (every branch); a branch sub-row drops just that branch.
    // Matched by (repoRoot, branch), which lives on each record.
    func dismissSelectedOutcome() {
        let records = handoffLedger.all()
        let rowKeys = branchKeysForRows(visibleOutcomeGroups())
        guard !rowKeys.isEmpty else { return }
        let index = min(max(0, outcomeSelectedIndex), rowKeys.count - 1)
        let targets = Set(rowKeys[index])
        guard !targets.isEmpty else { return }
        let ids = records
            .filter { targets.contains(Self.outcomeKey($0.repoRoot, $0.branch)) }
            .map(\.id)
        handoffLedger.remove(ids: ids)
        let newCount = outcomeRowCount()
        if outcomeSelectedIndex >= newCount { outcomeSelectedIndex = max(0, newCount - 1) }
        handoffsRevision += 1
    }

    // Per-row branch keys in render order, matching outcomeRowCount: a header
    // (drops all the group's branches), then one row per branch sub-row (drops
    // just that branch). Same for ticket and repo groups.
    private func branchKeysForRows(_ groups: [TicketGroup]) -> [[String]] {
        var rows: [[String]] = []
        for group in groups {
            rows.append(group.branches.map { Self.outcomeKey($0.repoRoot, $0.branch) })
            rows.append(contentsOf: group.branches.map { [Self.outcomeKey($0.repoRoot, $0.branch)] })
        }
        return rows
    }

    // The About category's one actionable row. Named for the repo rather than
    // for GitHub because the release-notes and disconnect rows open GitHub too,
    // at unrelated URLs.
    func openRepository() {
        if let url = URL(string: Self.repositoryURL) {
            NSWorkspace.shared.open(url)
        }
    }

    // Set while a sign-in started from Settings or the PRs tab is waiting for
    // its code, so the code is copied and GitHub's page opened the moment it
    // arrives and all that is left is to paste. The Tickets card leaves it off.
    var githubSignInOpensBrowser = false

    // Settings "Connect GitHub" and the PRs tab's button: the Tickets card's
    // sign-in. While a code waits, ⏎ copies it and opens GitHub's page for
    // it, as the card's button does; while one is being asked for, nothing.
    func connectGithub() {
        switch githubSignIn {
        case .idle, .failed:
            githubSignInOpensBrowser = true
            startGithubSignIn?()
        case .requesting:
            break
        case let .awaitingApproval(userCode, verificationURI):
            Self.copyGithubCodeAndOpen(code: userCode, url: verificationURI)
        }
    }

    static func copyGithubCodeAndOpen(code: String, url: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        if let target = URL(string: url) { NSWorkspace.shared.open(target) }
    }

    // Settings "Disconnect GitHub": wipe the local token + PR state, then open
    // GitHub's authorized-apps page so the user can fully revoke there too
    // (clearing locally stops us using it but doesn't revoke server-side).
    func disconnectGithub() {
        GitHubAuth.clearToken()
        // The gh login stays usable; only the app's own token goes.
        githubSignedIn = githubUsesCLILogin
        githubSignIn = .idle
        githubSignInNote = nil
        pullRequestByBranch = [:]
        if let url = URL(string: "https://github.com/settings/applications") {
            NSWorkspace.shared.open(url)
        }
    }

    func setGithubTeamReviews(_ on: Bool) {
        githubTeamReviews = on
        ConfigFile.write(key: "STACKNUDGE_GITHUB_TEAM_REVIEWS", value: on ? "true" : "false")
        prSelectedIndex = min(prSelectedIndex, max(0, pullRequestRows.count - 1))
    }

    func toggleHideShipped() {
        hideShippedTickets.toggle()
        ConfigFile.write(key: "STACKNUDGE_HIDE_SHIPPED",
                         value: hideShippedTickets ? "true" : "false")
    }
    // Usage tab: which connected client's quota is shown (index into
    // availableUsageClients). ↑/↓ move it; read through clampedUsageClientIndex
    // so a client losing its data can't strand the selection out of range.
    @Published var usageClientIndex: Int = 0 { didSet { widgetQuotaCache = nil } }
    // When true, keyboard focus is inside the Usage detail pane: ↑/↓ scroll it
    // rather than switching client. →/Enter steps in; ← steps back out.
    @Published var usageDetailFocused: Bool = false
    // Which pane of the detail carousel is showing. While the detail holds
    // focus, → steps forward through the panes and ← steps back — stepping back
    // off the first pane hands focus to the client list, so the carousel reads
    // as one more press of the same key rather than a separate focus level.
    @Published var usagePane: UsagePane = .quota
    // Series metric the history pane plots. ↑/↓ cycle it (that pane has nothing
    // to scroll, unlike the quota pane).
    @Published var usageMetric: UsageMetric = .outputTokens
    // Window the history pane covers. W cycles it. Narrower windows are a
    // re-bucket of the same cached entries, so switching costs no I/O.
    @Published var usageWindow: UsageWindow = .widest
    // Long-lived parse cache. Owned per-nav rather than global so nothing leaks
    // between instances, and so tests can drive a clean one.
    // Shared with PiUsageProbe so pi's transcripts are parsed once for both the
    // graph and the budget. The store retains the widest span any caller asks
    // for, so the graph's 24h refresh can't evict the budget's week.
    let usageStore = UsageHistoryStore()
    // Replayed transcript history for the selected client, keyed so switching
    // client doesn't show another client's numbers while a scan is in flight.
    @Published var usageSeries: UsageSeries?
    @Published var usageSeriesClient: UsageClient?
    @Published var usageSeriesLoading: Bool = false
    private var usageSeriesScannedAt: Date?
    private var usageSeriesScanning = false

    // Connected clients that currently have quota to show, in display order:
    // each of Claude and Codex as its default login then every other one, and
    // the rest.
    var availableUsageClients: [UsageClient] {
        let clients = UsageClient.fixedCases.flatMap { client -> [UsageClient] in
            switch client {
            case .claude: return [client] + claudeLogins.map(UsageClient.claudeLogin)
            case .codex:  return [client] + codexLogins.map(UsageClient.codexLogin)
            default:      return [client]
            }
        }
        return clients.filter(isUsageClientAvailable)
    }

    // Who the row's login is, for the top of its card; nil for a client with
    // no login to name.
    func accountInfo(for client: UsageClient) -> AccountInfo? {
        switch client {
        case .claude:                 return claudeDefaultInfo
        case .claudeLogin(let login): return login.info
        case .codex:                  return codexDefaultInfo
        case .codexLogin(let login):  return login.info
        default:                      return nil
        }
    }

    // Either Codex row's snapshot; nil for any other client.
    func codexQuota(for client: UsageClient) -> CodexQuotaSnapshot? {
        switch client {
        case .codex:                 return codexQuota
        case .codexLogin(let login): return codexLoginQuotas[login.codexHome]
        default:                     return nil
        }
    }

    // Either Claude row's snapshot; nil for any other client.
    func claudeQuota(for client: UsageClient) -> QuotaSnapshot? {
        switch client {
        case .claude:                 return quota
        case .claudeLogin(let login): return claudeLoginQuotas[login.configDir]
        default:                      return nil
        }
    }

    // A client earns a row when it has a drawable tier, or when it has an error
    // to report — a cold rate-limit or a failed refresh with no prior snapshot —
    // so the note renders on its own detail pane rather than the tab's global
    // empty state. A held-stale snapshot keeps a tier, so it also stays listed.
    // Uniform across all three so any client that populates quotaErrors can
    // surface it, not just Claude.
    private func isUsageClientAvailable(_ client: UsageClient) -> Bool {
        if quotaErrors[client] != nil { return true }
        switch client {
        case .claude, .claudeLogin: return claudeQuota(for: client)?.hasTier == true
        case .codex, .codexLogin: return codexQuota(for: client)?.hasTier == true
        case .antigravity: return antigravityQuota?.hasTier == true
        case .pi:          return piQuota?.hasTier == true
        }
    }

    var clampedUsageClientIndex: Int {
        let count = availableUsageClients.count
        guard count > 0 else { return 0 }
        return max(0, min(usageClientIndex, count - 1))
    }

    func selectNextUsageClient() {
        let count = availableUsageClients.count
        guard count > 1 else { return }
        usageClientIndex = min(clampedUsageClientIndex + 1, count - 1)
    }

    func selectPrevUsageClient() {
        guard availableUsageClients.count > 1 else { return }
        usageClientIndex = max(clampedUsageClientIndex - 1, 0)
    }

    // ⌘↑/↓ — jump to the first / last connected client.
    func selectFirstUsageClient() { guard !availableUsageClients.isEmpty else { return }; usageClientIndex = 0 }
    func selectLastUsageClient()  { let count = availableUsageClients.count; guard count > 0 else { return }; usageClientIndex = count - 1 }

    // MARK: - Usage detail carousel

    var selectedUsageClient: UsageClient? {
        let clients = availableUsageClients
        guard !clients.isEmpty else { return nil }
        return clients[clampedUsageClientIndex]
    }

    // The compact widget's gauge mirrors the Usage tab's selection rather than
    // carrying its own, so the pill and the tab can never disagree about whose
    // numbers you're looking at. All three probes already run on the same tick
    // (see runQuotaProbe), so switching client costs no extra I/O.
    // Memoised because CompactView reads it from ~16 places per body pass and
    // the pill re-renders at 10Hz while an agent is busy — recomputing meant
    // rebuilding availableUsageClients every time. Invalidated by didSet on each
    // input it reads (every snapshot, the extra logins, usageClientIndex, and
    // quotaErrors), so the cache can't outlive its sources.
    private var widgetQuotaCache: WidgetQuota?

    var widgetQuota: WidgetQuota {
        if let widgetQuotaCache { return widgetQuotaCache }
        let value = WidgetQuota.make(client: selectedUsageClient,
                                     claude: selectedUsageClient.flatMap(claudeQuota(for:)),
                                     codex: selectedUsageClient.flatMap(codexQuota(for:)),
                                     antigravity: antigravityQuota,
                                     pi: piQuota)
        widgetQuotaCache = value
        return value
    }

    // The mascots' quota-stress signal: the selected client's tighter window, as
    // the pill shows. With a Claude or Codex row selected it's every login's of
    // that client instead, so a team seat running hot still shows while you're
    // looking at your own plan, and the other way round.
    var stressPeakUtilization: Double {
        let selected = widgetQuota.peakUtilization
        let peaks: [Double]
        switch selectedUsageClient {
        case .claude, .claudeLogin:
            peaks = ([quota] + claudeLogins.map { claudeLoginQuotas[$0.configDir] })
                .compactMap { $0 }
                .map { max($0.fiveHour?.utilization ?? 0, $0.sevenDay?.utilization ?? 0) }
        case .codex, .codexLogin:
            peaks = ([codexQuota] + codexLogins.map { codexLoginQuotas[$0.codexHome] })
                .compactMap { $0 }
                .map { max($0.primary?.utilization ?? 0, $0.secondary?.utilization ?? 0) }
        default:
            peaks = []
        }
        return max(selected, peaks.max() ?? 0)
    }

    // The cached series, but only when it belongs to the client on screen — a
    // scan that finished for a previous selection must not render under a new one.
    func usageSeries(for client: UsageClient) -> UsageSeries? {
        guard usageSeriesClient == client else { return nil }
        return usageSeries
    }

    // → while the detail holds focus. Returns false when already on the last
    // pane so the caller knows the keystroke had nothing to do.
    @discardableResult
    func advanceUsagePane() -> Bool {
        let panes = UsagePane.allCases
        guard let index = panes.firstIndex(of: usagePane), index + 1 < panes.count else { return false }
        usagePane = panes[index + 1]
        if usagePane == .history { refreshUsageSeries() }
        return true
    }

    // ← while the detail holds focus. Returns false on the first pane, which is
    // the caller's signal to hand focus back to the client list.
    @discardableResult
    func retreatUsagePane() -> Bool {
        let panes = UsagePane.allCases
        guard let index = panes.firstIndex(of: usagePane), index > 0 else { return false }
        usagePane = panes[index - 1]
        return true
    }

    func cycleUsageMetric(forward: Bool) {
        let metrics = UsageMetric.allCases
        let index = metrics.firstIndex(of: usageMetric) ?? 0
        let next = forward ? (index + 1) % metrics.count
                           : (index - 1 + metrics.count) % metrics.count
        usageMetric = metrics[next]
    }

    // W on the history pane. Re-buckets the cached entries for the new window
    // rather than re-reading anything, so this is synchronous and instant — the
    // store always retains the widest window for exactly this reason.
    func cycleUsageWindow() {
        let windows = UsageWindow.allCases
        let index = windows.firstIndex(of: usageWindow) ?? 0
        usageWindow = windows[(index + 1) % windows.count]
        guard let client = selectedUsageClient,
              let source = client.historySource,
              usageSeries(for: client) != nil
        else { return }
        usageSeries = usageStore.series(source: source, window: usageWindow)
    }

    // Replay the selected client's transcripts on a background queue. The store
    // skips files that haven't changed and resumes mid-file for those that have,
    // so a repeat call costs the directory walk (~94 ms) rather than a full parse
    // (~1050 ms). The freshness gate is therefore short — just enough to stop key
    // repeat from queueing work. `force` is the R key, which always re-reads.
    func refreshUsageSeries(force: Bool = false) {
        guard let client = selectedUsageClient, let source = client.historySource else {
            usageSeries = nil
            usageSeriesClient = selectedUsageClient
            return
        }
        guard !usageSeriesScanning else { return }
        if !force,
           usageSeriesClient == client,
           let scannedAt = usageSeriesScannedAt,
           Date().timeIntervalSince(scannedAt) < Self.usageSeriesFreshness {
            return
        }

        // Only show the spinner on a first read; a warm re-read lands fast enough
        // that flashing a loading state would just be a flicker.
        let isFirstRead = usageSeries == nil || usageSeriesClient != client
        usageSeriesScanning = true
        usageSeriesLoading = isFirstRead
        let store = usageStore

        DispatchQueue.global(qos: .utility).async {
            // Only the I/O happens off-main. Bucketing is deliberately left to the
            // completion below rather than done here against a captured window:
            // pressing W during an in-flight scan would otherwise have its
            // re-bucket silently reverted by this completion, leaving the header
            // claiming one window while the chart showed another.
            store.refresh(source: source, retaining: UsageWindow.widest.seconds)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                // Pure computation over entries already in memory (~1 ms), so
                // running it on main is cheaper than the risk of a stale window.
                self.usageSeries = store.series(source: source, window: self.usageWindow)
                self.usageSeriesClient = client
                self.usageSeriesScannedAt = Date()
                self.usageSeriesLoading = false
                self.usageSeriesScanning = false
            }
        }
    }

    // Short enough that the graph feels live, long enough that holding a key
    // down doesn't queue redundant walks. The incremental store is what makes
    // this affordable — it was 60s when every refresh meant a full re-parse.
    private static let usageSeriesFreshness: TimeInterval = 5
    // Transient feedback for the "Check for updates…" action row.
    // Set by PanelController around UpdateChecker.check(); cleared
    // back to .idle a few seconds after a terminal result so the
    // row reads "Check for updates…" again on subsequent visits.
    @Published var updateCheckStatus: UpdateCheckStatus = .idle
    // Which releases the updater follows (STACKNUDGE_UPDATE_CHANNEL); see
    // UpdateChannel. Changing it re-asks, since an offer from the other
    // channel no longer applies.
    @Published var updateChannel: UpdateChannel = .stable
    var onUpdateChannelChanged: (() -> Void)?
    // Threshold-crossing notifications. quotaAlertsEnabled is the master
    // switch; quotaAlertThreshold is the single percent value used across
    // all tiers — banner fires once per period when any tier reaches it.
    // Slack delivery. The credential itself lives in the Keychain (SlackAuth);
    // these are just the switches and the connection status the Settings rows
    // render. See SlackDelivery for what each gate means.
    // Setup state. Delivery needs both a bot token (Keychain) and a member ID;
    // either missing and nothing is sent, so a half-finished setup is inert
    // rather than silently misdirected.
    @Published var slackTokenPresent: Bool = false
    @Published var slackMemberID: String?
    @Published var slackMemberLabel: String?
    @Published var slackIdentityFromEmail: Bool = false
    // Last paste / test / delivery outcome, shown on the relevant row.
    @Published var slackSetupNote: String?
    @Published var slackError: String?
    @Published var slackEnabled: Bool = false
    @Published var slackIdleMinutes: Int = 5
    @Published var slackIncludeDetail: Bool = false
    @Published var slackNotifyOnStop: Bool = false

    // Which pane of the Events tab is showing. `live` is the triage queue —
    // capped, prunable, and gone on quit. `history` is the durable log behind
    // it. Deliberately a second pane rather than merged into the queue: the
    // live list is an action list, and salting it with dead records would make
    // ⏎ and ⌫ mean different things depending on the row.
    @Published var eventsPane: EventsPane = .live
    @Published var historyQuery: String = "" {
        didSet { if historyQuery != oldValue { historyMemo = nil } }
    }
    // True while any text field in the panel has focus, when Esc cancels the
    // field rather than hiding the panel. Kept by PanelController from the
    // panel's first responder.
    @Published var editingText = false
    // Whether Esc cancels something rather than hiding the panel: a focused
    // text field, or a shortcut being recorded.
    var escapeCancels: Bool { editingText || recordingHotkey || recordingSpeakHotkey }
    // Where ← leaves the Permissions page for: .settings, or .bootstrap when
    // setup opened it. Setup has no tab strip, so the page keeps that look too.
    @Published var permissionsReturnMode: PanelMode = .settings
    // Clear all is destructive, so the first C only asks; the footer then
    // offers C to confirm and Esc to cancel.
    @Published var confirmingClear = false
    // The tag chip row has the keyboard (F), and the chip it is on. The cursor
    // outlives the focus so F returns to the chip last used.
    @Published var chipsFocused = false
    @Published var chipCursor: FeedChip = .all
    // Bumped when the panel's key handler wants the history filter field to take
    // the keyboard (the user pressed / or started typing). A counter rather than
    // a Bool because @FocusState can't be driven from an ObservableObject
    // directly, and repeat requests have to re-fire after the view has already
    // handled one. See PanelContentView.eventsBody.
    @Published var historyFilterFocusRequests: Int = 0
    // Loaded once at launch and appended to in memory as events arrive, so the
    // pane never re-reads the file while the panel is open.
    @Published var historyRecords: [EventRecord] = [] {
        didSet { historyMemo = nil }
    }
    // Selected row in the history pane. ↑↓ / ⌘↑↓ moving a selection is how
    // every other list in the panel reads, and it's the only way to walk a
    // 30-day log from the keyboard. ⏎ brings the row's session forward while it
    // is still running; the record itself carries no FIFO and no PID.
    @Published var historySelectedID: EventRecord.ID?
    // Settings → Event history. Off stops recording; what's already on disk
    // stays readable until the user clears it.
    @Published var eventHistoryEnabled: Bool = true

    func focusHistoryFilter() { historyFilterFocusRequests += 1 }

    // Only a row the pane is showing: ⏎ and the footer's Focus hint act on
    // what's on screen, not on a row the filter has hidden.
    var selectedHistoryRecord: EventRecord? {
        guard let historySelectedID else { return nil }
        return filteredHistory.first { $0.id == historySelectedID }?.record
    }

    // The rows the history pane is showing. Lives here rather than in the view
    // so the key handler moves the selection over exactly what's on screen.
    //
    // Kept until the records or the query change. The pane, its footer and the
    // key handler all read it on every redraw, and a fresh one meant filtering
    // up to 10,000 records and working out every row's id each time.
    var filteredHistory: [HistoryEntry] {
        if let historyMemo { return historyMemo }
        let rows = Self.filterHistory(historyRecords, query: historyQuery)
            .map { HistoryEntry(id: $0.id, record: $0) }
        historyMemo = rows
        return rows
    }

    private var historyMemo: [HistoryEntry]?

    static func filterHistory(_ records: [EventRecord], query: String) -> [EventRecord] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return records }
        return records.filter { $0.matches(needle) }
    }

    // Clamped at both ends rather than wrapping, matching the live queue and the
    // Sessions list.
    func moveHistorySelection(_ delta: Int) {
        let rows = filteredHistory
        guard !rows.isEmpty else { return }
        // No live selection — nothing picked yet, or the filter just dropped the
        // row that was. Land on the newest row rather than stepping off it:
        // treating "unselected" as index 0 (which is what the live queue's
        // `?? 0` does) makes the first ↓ skip the top row.
        guard let current = rows.firstIndex(where: { $0.id == historySelectedID }) else {
            historySelectedID = rows.first?.id
            return
        }
        historySelectedID = rows[min(max(current + delta, 0), rows.count - 1)].id
    }

    func jumpHistorySelection(toLast: Bool) {
        let rows = filteredHistory
        guard !rows.isEmpty else { return }
        historySelectedID = toLast ? rows.last?.id : rows.first?.id
    }

    // Minutes between reminders for a permission prompt nobody has answered,
    // and minutes of silence before a still-busy session is called stalled.
    // 0 disables each. See AttentionPolicy for what counts as unanswered.
    @Published var remindMinutes:  Int = 2
    @Published var stalledMinutes: Int = 0
    // Permission prompts currently blocking an agent, refreshed by
    // PanelController's attention tick. Drives the menu-bar count.
    @Published var pendingPromptCount: Int = 0
    // Session composite keys (SessionPersistence.key) currently flagged as
    // stalled, so the Sessions tab can mark the rows without re-deriving the
    // threshold per row.
    @Published var stalledSessionKeys: Set<String> = []

    @Published var quotaTrackingEnabled: Bool = true
    @Published var quotaAlertsEnabled:   Bool = true
    @Published var quotaShowRemaining:   Bool = false

    // Settings → Away. Whether the app locks the screen when the presence
    // signal says you've gone. The signal comes from a service extension (Away,
    // or anything else trusted with it), so the only app setting is what to do
    // about it. On by default: installing Away and choosing a phone is already
    // the opt-in.
    @Published var awayLock: Bool = true
    // Whether trusted extensions may bring a session forward or open the panel.
    @Published var extensionActionsEnabled: Bool = false
    // What the presence signal currently says, and which extension holds it
    // (nil when none does). Set by PanelController from the signal registry.
    // The holder's Settings page carries the lock row, since locking is the
    // app's reaction to what that extension reports.
    @Published var isAway: Bool = false
    @Published var presenceHolderID: String? = nil {
        didSet { if presenceHolderID != oldValue { settingsLayoutChanged() } }
    }
    // Every loaded extension's page under Settings → Extensions, in install
    // order. A page that goes away while it is open hands the pane back to the
    // list, where its row was.
    @Published var extensionSettingsPages: [ExtensionSettingsPage] = [] {
        didSet { if extensionSettingsPages != oldValue { settingsLayoutChanged() } }
    }

    // The holder or the pages changed, which can add or remove the lock row,
    // a page's rows, or a whole category. A category that has gone hands the
    // pane back to Extensions, where its card was; otherwise the selection
    // follows its row, the same re-anchor every other reshaping input does.
    private func settingsLayoutChanged() {
        if case .extensionPage(let id) = settingsCategory, rows(in: settingsCategory).isEmpty {
            return settingsBack(to: .extensions, on: .installedExtension(id))
        }
        if rows(in: settingsCategory).isEmpty { settingsDetailFocused = false }
        reanchorSettingSelection()
    }

    // Where the lock row lives: on the holder's page, which every loaded
    // extension has. Should the holder have none (a record from before it
    // failed to load, say), the row goes on the Extensions list itself, so the
    // toggle exists whenever something can lock the screen.
    var lockRowOnTheList: Bool {
        guard let holder = presenceHolderID else { return false }
        return !extensionSettingsPages.contains { $0.id == holder }
    }
    // The saved value of every declared key on those pages, as the config
    // file holds it; a key that's unset is absent.
    @Published var extensionConfigValues: [String: String] = [:]
    // What each service last offered for its dynamic keys (ExtensionHost.choices).
    @Published var extensionChoices: [String: [String: [ConfigOption]]] = [:]
    // One line per page from the extension's latest document.
    @Published var extensionStatus: [String: String] = [:]
    // The value a picker on an extension's page is showing while it's being
    // picked. Written to the config file only when the pick settles, so the
    // extension hears one change rather than one per step (Away would forget
    // its phone on every step through the list).
    struct ExtensionPick: Equatable {
        let id: String
        let key: String
        var value: String
    }
    @Published private(set) var extensionPick: ExtensionPick?
    // Told after an extension's value is saved, so the host can pass it on.
    var onExtensionConfigChanged: (String) -> Void = { _ in }
    // The page's Update and Remove rows, and ⌘⌫ on the list.
    var onUpdateExtension: (String) -> Void = { _ in }
    // An install or update waiting for its second press (ExtensionCatalog
    // owns it; mirrored here for the page's Update row), and how to drop it.
    @Published var extensionConfirming: String?
    var onCancelUpdateConfirmation: () -> Void = {}
    private var modeJustChanged = false
    var onRemoveExtension: (String) -> Void = { _ in }
    // The short status on each Extensions list row, from PanelController.
    @Published var extensionListStatus: [String: String] = [:]
    // The Browse row's trailing text (ExtensionCatalog.browseRowValue).
    @Published var browseExtensionsValue: String = ""
    // The Other catalogues row's trailing text (ExtensionSources.settingsValue).
    @Published var extensionSourcesValue: String = ""

    // A text key being typed into on its row: the extension, the key and the
    // text so far. Saved on ⏎; Esc, or ⌫ in an empty field, puts it back.
    @Published var extensionTextEdit: ExtensionPick?
    // Why the last ⏎ didn't save, shown under the field until the next edit.
    @Published var extensionTextProblem: String?
    // Bumped to hand the field first-responder status when editing starts.
    @Published private(set) var extensionTextFocusRequests = 0
    // Where an extension's values are written. Injected for tests, which must
    // never touch the real config file.
    var persistExtensionValue: (String, String?) -> Void = ExtensionConfigValue.writeToConfigFile

    // Which Settings category the sidebar has selected, and whether focus has
    // stepped into its rows. Changing category resets the row selection, or the
    // index would point into the previous category's list.
    @Published var settingsCategory: SettingsCategory = .notifications {
        didSet {
            guard oldValue != settingsCategory else { return }
            pickingValue = false
            selectFirstCategoryRow()
        }
    }
    @Published var settingsDetailFocused = false {
        didSet { if !settingsDetailFocused { pickingValue = false } }
    }
    // True while a value row is being picked: Space or ⏎ on the row starts it,
    // ←/→ then step the value, and Space or ⏎ again settles it. Moving off the
    // row or out of the category list settles it too.
    @Published var pickingValue = false {
        didSet {
            guard pickingValue != oldValue else { return }
            if pickingValue { beginExtensionPick() } else { settleExtensionPick() }
        }
    }

    // ⌘1…⌘9. Tabs past this are reachable by ←/→ only.
    static let maxNumberedTabs = 9

    // Tabs contributed by installed extensions, in install order. Empty until
    // the extension runtime populates it.
    // didSet rather than a call site: a reconcile you have to remember to call
    // is one you forget, and its tests pass either way.
    // Mirrored onto nav so Settings can show it without reaching into the host —
    // the row is rendered by the same exhaustive switch as every other setting,
    // which only has nav.
    @Published var refusedExtensionCount = 0
    // Installed and refused extensions, as the Extensions category renders
    // them. Published here rather than read from the host in the view because
    // SettingsView takes only nav — and because nav is already where the host
    // pushes its tab list, so this extends one data flow rather than adding a
    // second.
    // Installed extensions whose source publishes a newer version: the Settings
    // tab dot and the attention row read this.
    var extensionsWithUpdates: [ExtensionRow] { installedExtensions.filter(\.updateAvailable) }

    @Published var installedExtensions: [ExtensionRow] = [] {
        // The one list that is genuinely dynamic *within* a category, and the
        // only one that had no hook. Every other input that reshapes
        // settingsRows re-anchors: updateAvailable, missingPermissions and
        // unwiredAgents all do.
        //
        // Without it, removing an extension left selectedSettingIndex pointing
        // at the same *number* in a shorter list — so the ring moved onto the
        // card below the one just deleted, and pressing ⏎ again opened an
        // extension nobody chose, with its Remove button under the cursor that
        // had just clicked Remove. Removing several in a row is exactly the
        // flow that happens in.
        didSet {
            guard oldValue != installedExtensions else { return }
            settingsLayoutChanged()
        }
    }

    // The row Settings should land on when it is re-entered from one of its own
    // sub-pages, consumed once by SettingsView.onAppear.
    //
    // That view resets to the category sidebar on every appearance, which is
    // right for a fresh visit and wrong for a return: the Extensions category
    // now holds a card per installed extension, so opening the third one and
    // stepping back put the keyboard back on the sidebar, four keystrokes from
    // where it had just been. Configuring two extensions in a row is exactly
    // the flow that happens in.
    var settingsResumeRow: SettingsRow?

    @Published var extensionTabs: [ExtensionTab] = [] {
        didSet { reconcileModeWithTabs() }
    }

    // Badges the widget shows for extensions that opted in. Published by
    // ExtensionHost only when they change, so the pill isn't redrawn on every
    // scheduled refresh.
    @Published var extensionGlances: [ExtensionGlance] = []

    // Extensions whose urgent badge also shows beside the menu bar icon. Off
    // until asked for: the menu bar is shared space, and on a notched Mac a
    // wide item can push others out of sight.
    @Published var menuBarExtensions: Set<String> = []
    static let menuBarExtensionsKey = "STACKNUDGE_MENU_BAR_EXTENSIONS"
    // Injectable so a test never writes the real config.
    var persistMenuBarExtensions: (String) -> Void = {
        ConfigFile.write(key: PanelNav.menuBarExtensionsKey, value: $0)
    }

    var menuBarGlances: [ExtensionGlance] {
        extensionGlances.filter { menuBarExtensions.contains($0.id) }
    }

    // The name is only worth its width when more than one extension could be
    // talking. Counted from the pages rather than the saved ids, which can
    // outlive an extension: one deleted by hand, or updated to have no badge.
    var namesMenuBarGlances: Bool {
        extensionSettingsPages.filter { $0.hasGlance && menuBarExtensions.contains($0.id) }.count > 1
    }

    // One key holding the ids, since an id may contain a dash and a config key
    // may not. Anything that isn't an id is dropped, so a hand edit can't put
    // it back in the file.
    static func parseMenuBarExtensions(_ raw: String?) -> Set<String> {
        Set((raw ?? "").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter(ExtensionManifest.isValidID))
    }

    // Removed, so installing it again starts from off like any other.
    func forgetMenuBarExtension(_ id: String) {
        guard menuBarExtensions.contains(id) else { return }
        toggleMenuBarExtension(id)
    }

    func toggleMenuBarExtension(_ id: String) {
        menuBarExtensions.formSymmetricDifference([id])
        persistMenuBarExtensions(menuBarExtensions.sorted().joined(separator: ","))
    }

    // A click on the widget's chip: that extension's tab, on the transient
    // expand. The expand button leaves widget mode for good, and a chip asking
    // to be looked at shouldn't cost somebody their widget. The window expands
    // before the mode flips, so the tab renders into a panel-sized frame rather
    // than the pill's: the order postUpdate uses.
    func openGlance(_ id: String) {
        actions?.expandFromCompact()
        mode = .extensionTab(id)
    }

    // The tab order, and the only source of it: ⌘-number, ←/→ and the strip all
    // read this, so a tab can't be drawn fifth and answer to ⌘6.
    var orderedTabs: [PanelMode] {
        var tabs: [PanelMode] = [.events, .sessions, .usage, .outcomes]
        if githubActivityEnabled { tabs.append(.prs) }
        // First id wins. Two tabs sharing one id are structurally equal, so
        // ForEach drops a row, firstIndex(of:) can never reach the second, and
        // the lookup returns the first one's label for both.
        var seen = Set<String>()
        tabs += extensionTabs.compactMap { seen.insert($0.id).inserted ? .extensionTab($0.id) : nil }
        tabs.append(.settings)
        return tabs
    }

    func extensionTab(id: String) -> ExtensionTab? {
        extensionTabs.first { $0.id == id }
    }

    // An extension removed while its tab is open leaves mode on a tab that no
    // longer exists, which renders nothing.
    func reconcileModeWithTabs() {
        // An extension's own page is a level below its tab and goes the same
        // way when the extension does. Removing one in-app already navigates
        // away, so this catches the out-of-band case — the directory deleted
        // under the panel — which would otherwise leave the mode on a page
        // describing something that no longer exists.
        if case .extensionPage(let id) = settingsCategory,
           !installedExtensions.contains(where: { $0.id == id }) {
            settingsBack()
        }
        guard case .extensionTab = mode, !orderedTabs.contains(mode) else { return }
        mode = .events
    }
    @Published var quotaAlertThreshold:  Int  = 80
    // Background poll interval in minutes when the panel is hidden.
    // Visible-panel polling is fixed at 60s (see Panel.swift). Cycle
    // values intentionally constrained — finer granularity isn't
    // useful for a usage gauge that updates server-side every minute.
    @Published var quotaPollMinutes:     Int  = 5
    static let quotaPollMinuteOptions: [Int] = [1, 2, 5, 10, 15, 30]
    // Threshold for per-Claude-session context-window alerts, in thousands
    // of tokens. 0 = off (no banner ever). When a session's tokens cross
    // this value, PanelController fires a one-shot banner; dedup re-arms
    // when the session's tokens drop by ≥20K (compact signal). Absolute
    // tokens (not %) because Claude 4.x context windows vary by model.
    @Published var contextAlertThresholdK: Int = 0
    static let contextAlertThresholdOptions: [Int] = [0, 100, 150, 175, 200, 300, 500, 750]
    // Per-session cap on Events history. Each Claude session (or
    // agent+project bucket for non-Claude agents) keeps the newest N
    // events; a global ceiling of 100 in EventStore caps total growth.
    @Published var eventsPerSession: Int = 5
    static let eventsPerSessionOptions: [Int] = [3, 5, 10, 20, 50]
    // Compact widget mode. Shrinks the panel to a glance-only widget pinned
    // to a screen corner; clicking it expands back to the full panel.
    // On by default, and switched off by Settings → Appearance → Floating widget,
    // which persists STACKNUDGE_FLOATING_WIDGET (see the .floatingWidget case in
    // applyCycle). A config that predates it still carries STACKNUDGE_COMPACT_MODE,
    // which FloatingWidget.resolve reads, defaulting to on.
    //
    // Spelled out because two previous versions of this comment were wrong in
    // the same direction, and both cost review time on the PR that added the
    // extension refresh. It said compact mode was "always-on" and "forced to
    // true in loadFromConfig", then that there was no toggle. Neither holds:
    // anyone who has turned the Widget off carries false durably.
    //
    // The distinction is load-bearing rather than pedantic. The non-compact
    // panel is ordered out rather than torn down, so its view tree survives
    // hiding and onAppear never fires again — a real code path with real users
    // that "always-on" invites you to treat as dead.
    // Whether the panel runs as the pill. It follows widgetPreferred, the
    // Floating widget setting: it is true only for Pill.
    @Published var compactMode:   Bool = true
    @Published var widgetPreferred = true
    var floatingWidget: FloatingWidget { companionEnabled ? .companion : (widgetPreferred ? .pill : .off) }
    @Published var compactCorner: CompactCorner = .topRight
    // When true (default), releasing a drag snaps the pill to the nearest
    // screen corner (STACKNUDGE_COMPACT_CORNER is the source of truth). When
    // false, the pill stays where it is dropped and its absolute origin is
    // persisted in STACKNUDGE_COMPACT_POS.
    @Published var compactSnap: Bool = true
    // The pill's last free-placement origin (absolute screen coords). Only
    // meaningful while compactSnap is false; nil until the user first drops
    // the pill in free mode. Written through setCompactFreeOrigin so the
    // config key stays in sync.
    @Published private(set) var compactFreeOrigin: CGPoint?
    @Published var compactContent: CompactContent = .sessions
    @Published var mascot:        MascotKind = .robot
    // The floating companion character, independent of the pill above.
    @Published var companionEnabled = false
    @Published var companionSize: CompanionSize = .medium
    @Published var companionOutfit: CompanionOutfit = .auto
    @Published var companionOffered = false
    // A count of events waiting on you at the character's corner.
    @Published var companionBadge = true
    // A pose forced from Settings or the Option menu, never saved.
    @Published var companionPreviewPose: SkinMode?
    // Values other parts of the app feed to the companion.
    let companionInputs = CompanionInputs()
    @Published var theme:         AccentTheme = .cyan
    @Published var menuBarIcon:   MenuBarIconStyle = .color
    // Injectable so a test never writes the real config.
    var persistMenuBarIcon: (MenuBarIconStyle) -> Void = {
        ConfigFile.write(key: MenuBarIconStyle.configKey, value: $0.rawValue)
    }
    // Pill window alpha when at rest. 1.0 = fully opaque; lower values
    // let the desktop show through so the widget recedes. Applied
    // window-level so the NSVisualEffectView blur fades with it. Only
    // takes effect while in pill mode (compact + !expanded).
    @Published var compactAlpha:  Double = 1.0
    static let compactAlphaOptions: [Double] = [0.4, 0.6, 0.8, 1.0]
    // Transient: true when the widget was clicked → render full panel
    // at full size; resignKey resets this. Not persisted — purely a
    // session-local "the user wants details right now" flag.
    @Published var compactExpanded: Bool = false
    // Transient: true between mouseDown and mouseUp while dragging the
    // pill. CompactView reads this to skip its decorative TimelineView
    // animations so the main thread can keep up with AppKit's drag
    // handler. Reset by the controller's mouse-event monitor.
    @Published var compactDragging: Bool = false
    // Most recent NudgeKind for the mascot to react to. Set by
    // reactToEvent(_:) when EventStore appends a new event; cleared back to
    // nil after 0.8s so the reaction is a one-shot pulse rather than a
    // sticky state. Read by the per-mascot views in CompactView.
    @Published var lastEventReaction: NudgeKind?
    private var eventReactionClearTimer: Timer?
    // First-launch bootstrap wizard state. Populated by PanelController
    // on launch when Bootstrap.isInstalled() returns false; drives
    // BootstrapView (mode = .bootstrap).
    @Published var bootstrapAvailableAgents: [BootstrapAgent] = []
    @Published var bootstrapSelectedAgents:  Set<BootstrapAgent> = []
    @Published var bootstrapPhase:           BootstrapPhase = .idle
    @Published var bootstrapLog:             String = ""
    // Uninstall flow state. Reachable from Settings → "Uninstall stack-nudge…".
    @Published var uninstallPhase: UninstallPhase = .confirm
    @Published var uninstallLog:   String = ""

    // Reconciliation state. `unwiredAgents` is the live list of detected
    // agents whose hook configs don't reference our notify.sh. Drives the
    // "Set up X" banner at the top of Settings. Refreshed on app launch
    // and every Settings.onAppear so post-update / post-agent-install
    // scenarios surface naturally.
    //
    // `dismissedAgents` holds rawValue strings the user clicked away on;
    // persisted to ~/.stack-nudge/dismissed-agents.json so the banner
    // doesn't re-pester them between launches. An agent re-appears in
    // the banner if it leaves and re-enters the unwired set — eg they
    // wire it manually, then delete the entry; or upgrade lands new
    // event types we should wire.
    @Published var unwiredAgents:    [BootstrapAgent] = [] {
        didSet { if oldValue != unwiredAgents { reanchorSettingSelection() } }
    }
    @Published var dismissedAgents:  Set<String>      = []
    // Transient confirmation state. When the user clicks Set up on the
    // reconciliation banner, `recentlyWiredAgents` holds the agents we
    // just wired so the Settings view can flash a "✓ Wired up X" message
    // in place of the now-empty unwired banner. Cleared automatically
    // a few seconds later.
    @Published var recentlyWiredAgents: [BootstrapAgent] = []

    var actions: SettingsActions?
    // Wired by PanelController so nav can re-register the global hotkey
    // without owning the Hotkey instance directly. Returns true if the
    // new spec registered successfully.
    var setHotkey: ((String) -> Bool)?
    var setSpeakHotkey: ((String) -> Bool)?

    // Selectable thresholds for the Usage "Alert threshold" cycle row.
    // Sorted ascending so left/right arrows feel intuitive.
    static let quotaThresholds: [Int] = [50, 70, 80, 90, 95]

    static let macSounds = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink",
    ]

    static let speedMin = 0.60
    static let speedMax = 1.60
    static let speedStep = 0.05

    // Conversational, agent-flavoured preview phrases. Picked at random each
    // time the user cycles voices so they hear varied cadence and intonation
    // rather than the same word over and over.
    static let voicePreviewPhrases = [
        "Oh, I have a question.",
        "Could you take a look at this?",
        "I need your approval to continue.",
        "Just finished that task — want to review?",
        "Hey, I've got something to show you.",
        "Quick question before I move on.",
        "Hmm, this one's tricky. Mind helping?",
        "All done. Ready when you are.",
        "Should I proceed with this change?",
        "I'd love your input on this.",
    ]

    // Settings rows in render order — the single source of truth for both the
    // view (Settings.swift looks up indices from this) and keyboard nav
    // (selectedRow indexes into it). The conditionals keep render + dispatch in
    // sync automatically: the permissions row appears only when a grant is
    // missing and the update row only when an update is pending (both pin to the
    // top, permissions first), and Voice collapses to a single Download row
    // until the model is cached — no hand-maintained indices, no off-by-one to
    // chase.
    // Rows that need attention now. They render pinned above the split and
    // repeat across every category, so they stay reachable whichever one you're
    // in — and they index first, matching that render order.
    var settingsAttentionRows: [SettingsRow] {
        var rows: [SettingsRow] = []
        if !unwiredAgents.isEmpty { rows += [.wireAgents, .dismissAgents] }
        if !missingPermissions.isEmpty { rows.append(.permissions) }
        if updateAvailable != nil { rows.append(.update) }
        if !extensionsWithUpdates.isEmpty { rows.append(.extensionUpdates) }
        return rows
    }

    // The rows the keyboard can currently reach: the attention rows, then the
    // selected category's. Everything downstream — selectedSettingIndex,
    // index(of:), activate, applyCycle — keeps working against this unchanged.
    var settingsRows: [SettingsRow] {
        settingsAttentionRows + rows(in: settingsCategory)
    }

    func rows(in category: SettingsCategory) -> [SettingsRow] {
        switch category {
        case .notifications:
            return [.banner, .muteWhenFocused, .mute, .muteDuration,
                    .remindUnanswered, .stalledSessions,
                    .soundEnabled, .agentDoneSound, .permissionSound]
        case .voice:
            return [.voiceEnabled, .speakHotkey]
                + (voiceModelCached ? [.voice, .voiceSpeed] : [.downloadVoiceModel])
        case .appearance:
            return [.floatingWidget, .snapToCorners, .widgetCorner, .widgetOpacity,
                    .widgetContent, .mascot, .theme, .menuBarIcon]
        case .companion:
            // The way in sits above the settings while the companion is off, so
            // it is the first thing the keyboard lands on.
            return (companionEnabled ? [] : [.companionTurnOn])
                + [.companionBadge, .companionSize, .companionOutfit, .companionPreviewPose, .companionResetPosition]
        case .usage:
            return [.quotaTracking, .quotaAlerts, .alertThreshold,
                    .pollFrequency, .contextAlert, .showRemaining,
                    .piApiBudget, .piLocalBudget]
        // An extension's page, one level below the Extensions list: its
        // settings, the app's menu bar row when it has a glance, the app's
        // lock row when it holds presence, then Update
        // (only when there is one) and Remove. A refused extension has no
        // manifest to read settings from, so its page is Remove alone.
        case .extensionPage(let id):
            guard let page = extensionSettingsPages.first(where: { $0.id == id }) else {
                return installedExtensions.contains { $0.id == id } ? [.extensionRemove(id)] : []
            }
            let update = installedExtensions.first { $0.id == id }?.updateAvailable == true
            return page.keys.map { .extensionSetting(id, $0.key) }
                + (page.hasGlance ? [.extensionMenuBar(id)] : [])
                + (presenceHolderID == id ? [.awayLock] : [])
                + (page.usesActions ? [.extensionActions] : [])
                + (update ? [.extensionUpdate(id)] : [])
                + [.extensionRemove(id)]
        // A card per integration, each opening its own page, as the
        // Extensions list does: one flat list of both read as one integration.
        case .integrations:
            return Integration.allCases.map { .integration($0) }
        case .integrationPage(.slack):
            return [.slackPaste, .slackIdentity, .slackTest,
                    .slackEnabled, .slackIdle, .slackDetail, .slackStop]
        // Connect while signed out, Disconnect once signed in: the page is
        // somewhere to sign in from, not only to sign out.
        case .integrationPage(.github):
            return [.githubLinks, .githubActivity, .teamReviews, .hideShipped, githubSignedIn ? .disconnectGithub : .connectGithub]
        case .mcp:
            return [.mcpSetupClients, .mcpWrites]
        case .mcpSetupPage:
            return MCPClient.allCases.map { .mcpClient($0) }
        // Its own category rather than a row under Actions: extensions declare
        // STACKNUDGE_EXT_ keys, so per-extension configuration needs somewhere
        // to live, and it should not arrive by growing an unrelated category.
        //
        // The installed ones are listed here rather than only inside the
        // browser, because what you have installed is a setting and the browser
        // is for finding what you don't. Refusals are in this list too: a
        // refused extension is an installed thing that is broken, and splitting
        // it away from the installed ones is what produced an orange "Remove"
        // sitting directly above a card offering "Install".
        case .extensions:
            return installedExtensions.map { .installedExtension($0.id) }
                + (lockRowOnTheList ? [.awayLock] : []) + [.browseExtensions, .extensionSources, .extensionActions]
        case .panel:
            return [.hotkey, .pinPanel, .keepOpenWhenEmpty, .launchAtLogin, .tabTitleNames]
        case .events:
            return [.historyPerSession, .eventHistory, .clearHistory]
        case .actions:
            return [.editPhrases, .checkPermissions, .openConfig,
                    .releaseNotes, .updateChannel, .checkUpdates, .uninstall, .quit]
        // Version and hook-script freshness render above this row as a plain
        // note, not as rows: they are readouts with nothing to activate, and a
        // keyboard-selectable row that ignores Enter reads as broken.
        case .about:
            return [.openRepo]
        }
    }

    // The first row the detail actually renders. Index 0 is an attention row
    // whenever one exists, and those render above the split — so selecting 0
    // put the selection on a row the pane wasn't showing, and Enter fired it.
    // With an update pending that starts the updater; with unwired agents it
    // rewrites every detected agent's hook config. ↑ from here still walks up
    // into the banners, which is where they're drawn.
    func selectFirstCategoryRow() {
        selectedSettingIndex = settingsAttentionRows.count
    }

    // What SettingsView.onAppear calls instead of resetting outright. With no
    // row pending this is the old behaviour exactly; with one it re-enters the
    // detail on that row, switching category if the row lives in another one so
    // a resume can't silently land on index 0, which is an attention banner
    // whenever there is one, and ⏎ on that runs the updater.
    func resumeSettingsSelection() {
        let pending = settingsResumeRow
        settingsResumeRow = nil
        guard let pending,
              let category = category(containing: pending)
        else {
            settingsDetailFocused = false
            selectFirstCategoryRow()
            return
        }
        settingsCategory = category
        settingsDetailFocused = true
        selectedSettingIndex = index(of: pending)
    }

    // Put the selection back on the row it was on, wherever that row has moved
    // to. Called whenever the attention rows change, because they are what shift
    // every index behind them.
    //
    // A row that has gone entirely — the update that was installed, the agent
    // that got wired — hands the selection to the first row of the category
    // rather than to whatever inherited its index, since inheriting an index is
    // exactly how a keypress meant for a toggle ends up starting an updater.
    func reanchorSettingSelection() {
        guard let anchored = anchoredSettingRow else { return selectFirstCategoryRow() }
        guard let index = settingsRows.firstIndex(of: anchored) else {
            return selectFirstCategoryRow()
        }
        if selectedSettingIndex != index { selectedSettingIndex = index }
    }

    // Which category holds a row. index(of:) answers 0 for a row outside the
    // selected category, so anything reaching for a row by identity has to land
    // on its category first.
    func category(containing row: SettingsRow) -> SettingsCategory? {
        (settingsCategories + Integration.allCases.map { .integrationPage($0) } + [.mcpSetupPage]
            + installedExtensions.map { .extensionPage($0.id) })
            .first { rows(in: $0).contains(row) }
    }

    // The sidebar, in order. Extension and integration pages aren't in it:
    // each is a level below its category, reached from that category's list.
    var settingsCategories: [SettingsCategory] { SettingsCategory.allCases }

    // Which sidebar entry is lit: the list a page was opened from while the
    // page is open.
    var sidebarCategory: SettingsCategory {
        switch settingsCategory {
        case .extensionPage:   return .extensions
        case .integrationPage: return .integrations
        case .mcpSetupPage:    return .mcp
        default:               return settingsCategory
        }
    }

    // Where ← goes from the category's rows, as the footer names it.
    var settingsBackLabel: String {
        switch settingsCategory {
        case .extensionPage:   return "Extensions"
        case .integrationPage: return "Integrations"
        case .mcpSetupPage:    return "MCP"
        default:               return "Categories"
        }
    }

    // → or ⏎ on an installed extension's row opens its page.
    func openExtensionPage(_ id: String) {
        guard installedExtensions.contains(where: { $0.id == id }) else { return }
        settingsCategory = .extensionPage(id)
        settingsDetailFocused = true
        selectFirstCategoryRow()
    }

    // → or ⏎ on an integration's card opens its page.
    func openIntegrationPage(_ integration: Integration) {
        settingsCategory = .integrationPage(integration)
        settingsDetailFocused = true
        selectFirstCategoryRow()
    }

    // Straight to the GitHub activity toggle, for the keypad's "activity is off"
    // key. From elsewhere it is queued as the resume row, which SettingsView
    // consumes on appearing.
    func openGitHubActivity(settingsShowing: Bool) {
        pickingValue = false
        if settingsShowing {
            openIntegrationPage(.github)
            selectedSettingIndex = index(of: .githubActivity)
        } else {
            settingsResumeRow = .githubActivity
        }
    }

    // ⏎ on Set up for… opens the page of clients, each ticked or not as its
    // config says now.
    func openMCPSetupPage() {
        refreshMCPClients()
        settingsCategory = .mcpSetupPage
        settingsDetailFocused = true
        selectFirstCategoryRow()
    }

    // ← in a category's rows. From a page it goes back to the list it was
    // opened from, on the row that opened it; anywhere else, out to the
    // sidebar.
    func settingsBack() {
        switch settingsCategory {
        case .extensionPage(let id):
            settingsBack(to: .extensions, on: .installedExtension(id))
        case .integrationPage(let integration):
            settingsBack(to: .integrations, on: .integration(integration))
        case .mcpSetupPage:
            settingsBack(to: .mcp, on: .mcpSetupClients)
        default:
            settingsDetailFocused = false
        }
    }

    private func settingsBack(to category: SettingsCategory, on row: SettingsRow) {
        settingsCategory = category
        settingsDetailFocused = true
        if settingsRows.contains(row) { selectedSettingIndex = index(of: row) }
    }

    // Rows that → opens, like ⏎ does: the Extensions and Integrations lists',
    // each of which is a door to a page. Everywhere else → only steps a value
    // being picked.
    var selectedRowOpensOnRight: Bool {
        switch selectedRow {
        case .installedExtension, .browseExtensions, .extensionSources, .integration, .mcpSetupClients: return true
        default:                                                                                         return false
        }
    }

    // What ⌘⌫ removes: the extension whose row or Remove row is selected. The
    // only destructive key on these pages, and it takes no confirmation, so it
    // is bound nowhere else.
    var selectedRemovableExtension: String? {
        switch selectedRow {
        case .installedExtension(let id), .extensionRemove(let id): return id
        default:                                                     return nil
        }
    }

    // Whether →, ⏎ or Tab on the sidebar may step into the category's rows.
    // Not into one with no rows of its own: the selection would land on the
    // last attention banner above the split, and ⏎ there runs the updater or
    // rewrites hook config. Such a page says so in its header instead.
    var canEnterSettingsCategory: Bool { !rows(in: settingsCategory).isEmpty }

    @discardableResult
    func enterSettingsCategory() -> Bool {
        guard canEnterSettingsCategory else { return false }
        settingsDetailFocused = true
        selectFirstCategoryRow()
        return true
    }

    func label(for category: SettingsCategory) -> String {
        if case .extensionPage(let id) = category,
           let page = extensionSettingsPages.first(where: { $0.id == id }) {
            return page.name
        }
        return category.label
    }

    func selectNextCategory() {
        let all = settingsCategories
        guard let i = all.firstIndex(of: sidebarCategory) else { return }
        settingsCategory = all[(i + 1) % all.count]
    }

    func selectPrevCategory() {
        let all = settingsCategories
        guard let i = all.firstIndex(of: sidebarCategory) else { return }
        settingsCategory = all[(i - 1 + all.count) % all.count]
    }

    var rowCount: Int { settingsRows.count }

    // The row the keyboard selection currently points at (clamped to range).
    var selectedRow: SettingsRow? {
        let rows = settingsRows
        guard !rows.isEmpty else { return nil }
        return rows[min(max(0, selectedSettingIndex), rows.count - 1)]
    }

    // Flat index of a row in the current layout, so Settings.swift never
    // hard-codes a number.
    func index(of row: SettingsRow) -> Int { settingsRows.firstIndex(of: row) ?? 0 }

    // MARK: - Disk I/O

    // Trigger a one-shot mascot reaction tied to the kind of event that
    // just arrived. The pill mascot picks this up via @Published and runs
    // an 800ms animation specific to .stop / .permission / .other; we
    // clear it back to nil after the same window so the next event can
    // re-trigger (Published only re-fires on change).
    func reactToEvent(_ kind: NudgeKind) {
        lastEventReaction = kind
        eventReactionClearTimer?.invalidate()
        eventReactionClearTimer = Timer.scheduledTimer(withTimeInterval: 0.8,
                                                       repeats: false) { [weak self] _ in
            self?.lastEventReaction = nil
        }
    }

    // The Keychain readers, swapped out by tests: a fresh test binary reading
    // the real items makes macOS ask the user for their password.
    var githubToken: () -> String? = GitHubAuth.token
    var slackBotToken: () -> String? = SlackCredentials.botToken

    func loadFromConfig() {
        let config = ConfigFile.read()
        hotkeyDisplay   = config["STACKNUDGE_PANEL_HOTKEY"]    ?? "cmd+opt+n"
        speakHotkeyDisplay = config["STACKNUDGE_SPEAK_HOTKEY"] ?? "cmd+opt+s"
        bannerEnabled   = ConfigFile.bool(config, "STACKNUDGE_BANNER",    default: true)
        soundEnabled    = ConfigFile.bool(config, "STACKNUDGE_SOUND",     default: true)
        voiceEnabled    = ConfigFile.bool(config, "STACKNUDGE_VOICE",     default: false)
        muteWhenFocused = ConfigFile.bool(config, "STACKNUDGE_MUTE_WHEN_FOCUSED", default: true)
        tabTitleNames   = ConfigFile.bool(config, "STACKNUDGE_TAB_TITLE_NAMES", default: false)
        // Persistent default only — the live `muteUntil` is transient and
        // intentionally left untouched here so config reloads never clear it.
        let rawMuteDuration = Int(config["STACKNUDGE_MUTE_DURATION_MIN"] ?? "") ?? 30
        muteDurationMinutes = Self.muteDurationOptions.min(by: { abs($0 - rawMuteDuration) < abs($1 - rawMuteDuration) }) ?? 30
        panelPinned     = ConfigFile.bool(config, "STACKNUDGE_PANEL_PIN", default: true)
        keepOpenWhenEmpty = ConfigFile.bool(config, "STACKNUDGE_KEEP_OPEN_WHEN_EMPTY", default: false)
        // Source of truth for the toggle is the plist's presence on disk
        // (Bootstrap.isLaunchAtLoginEnabled) — the config key is just a
        // mirror used for parity with the other toggles. If the two ever
        // disagree (e.g. plist removed manually), trust the disk and
        // re-sync the config the next time the user touches the toggle.
        launchAtLogin   = Bootstrap.isLaunchAtLoginEnabled()
        soundStop       = config["STACKNUDGE_SOUND_STOP"]       ?? "Glass"
        soundPermission = config["STACKNUDGE_SOUND_PERMISSION"] ?? "Ping"
        voice           = config["STACKNUDGE_VOICE_NAME"]       ?? "af_aoede"
        voiceSpeed      = Double(config["STACKNUDGE_VOICE_SPEED"] ?? "") ?? 1.1
        githubLinkingEnabled = ConfigFile.bool(config, "STACKNUDGE_GITHUB", default: false)
        githubActivityEnabled = ConfigFile.bool(config, "STACKNUDGE_GITHUB_ACTIVITY", default: false)
        hideShippedTickets = ConfigFile.bool(config, "STACKNUDGE_HIDE_SHIPPED", default: false)
        githubTeamReviews = ConfigFile.bool(config, "STACKNUDGE_GITHUB_TEAM_REVIEWS", default: true)
        githubUseGH = ConfigFile.bool(config, "STACKNUDGE_GITHUB_USE_GH", default: true)
        githubSignedIn = githubUsesCLILogin || githubToken() != nil
        refreshGitHubCLILogin()
        quotaTrackingEnabled = ConfigFile.bool(config, "STACKNUDGE_QUOTA_TRACKING", default: true)
        quotaAlertsEnabled   = ConfigFile.bool(config, "STACKNUDGE_QUOTA_ALERTS",   default: true)
        quotaShowRemaining   = ConfigFile.bool(config, "STACKNUDGE_QUOTA_SHOW_REMAINING", default: false)
        awayLock             = ConfigFile.bool(config, "STACKNUDGE_AWAY_LOCK", default: true)
        extensionActionsEnabled = ConfigFile.bool(config, "STACKNUDGE_EXTENSION_ACTIONS", default: false)
        menuBarExtensions    = Self.parseMenuBarExtensions(config[Self.menuBarExtensionsKey])
        // Coerce out-of-list values to the nearest valid threshold so a
        // hand-edited config can't desync the cycle row's selection.
        let rawThreshold = Int(config["STACKNUDGE_QUOTA_THRESHOLD"] ?? "") ?? 80
        quotaAlertThreshold = Self.quotaThresholds.min(by: { abs($0 - rawThreshold) < abs($1 - rawThreshold) }) ?? 80
        // Same coercion for poll interval — snap to nearest valid option.
        let rawPoll = Int(config["STACKNUDGE_USAGE_POLL_MIN"] ?? "") ?? 5
        quotaPollMinutes = Self.quotaPollMinuteOptions.min(by: { abs($0 - rawPoll) < abs($1 - rawPoll) }) ?? 5
        let rawPiApi = Int(config["STACKNUDGE_PI_API_BUDGET"] ?? "") ?? PiBudget.apiDailyDefault
        piApiBudgetDaily = PiBudget.dailyOptions.min(by: { abs($0 - rawPiApi) < abs($1 - rawPiApi) })
            ?? PiBudget.apiDailyDefault
        let rawPiLocal = Int(config["STACKNUDGE_PI_LOCAL_BUDGET"] ?? "") ?? PiBudget.localDailyDefault
        piLocalBudgetDaily = PiBudget.dailyOptions.min(by: { abs($0 - rawPiLocal) < abs($1 - rawPiLocal) })
            ?? PiBudget.localDailyDefault
        let rawCtx = Int(config["STACKNUDGE_CONTEXT_ALERT_THRESHOLD"] ?? "") ?? 0
        contextAlertThresholdK = Self.contextAlertThresholdOptions.min(by: { abs($0 - rawCtx) < abs($1 - rawCtx) }) ?? 0
        eventHistoryEnabled = ConfigFile.bool(config, "STACKNUDGE_EVENT_HISTORY", default: true)
        slackEnabled       = ConfigFile.bool(config, "STACKNUDGE_SLACK", default: false)
        slackIncludeDetail = ConfigFile.bool(config, "STACKNUDGE_SLACK_DETAIL", default: false)
        slackNotifyOnStop  = ConfigFile.bool(config, "STACKNUDGE_SLACK_STOP", default: false)
        let rawSlackIdle = Int(config["STACKNUDGE_SLACK_IDLE_MIN"] ?? "") ?? 5
        slackIdleMinutes = SlackDelivery.idleMinuteOptions
            .min(by: { abs($0 - rawSlackIdle) < abs($1 - rawSlackIdle) }) ?? 5
        slackTokenPresent = slackBotToken() != nil
        let memberID = config["STACKNUDGE_SLACK_MEMBER_ID"]?
            .trimmingCharacters(in: .whitespaces) ?? ""
        slackMemberID = memberID.isEmpty ? nil : memberID
        let rawRemind = Int(config["STACKNUDGE_REMIND_MIN"] ?? "") ?? 2
        remindMinutes = AttentionPolicy.reminderMinuteOptions.min(by: { abs($0 - rawRemind) < abs($1 - rawRemind) }) ?? 2
        let rawStalled = Int(config["STACKNUDGE_STALLED_MIN"] ?? "") ?? 0
        stalledMinutes = AttentionPolicy.stalledMinuteOptions.min(by: { abs($0 - rawStalled) < abs($1 - rawStalled) }) ?? 0
        let chosen = FloatingWidget.resolve(config)
        widgetPreferred = chosen == .pill
        companionEnabled = chosen == .companion
        if config["STACKNUDGE_FLOATING_WIDGET"] == nil {
            ConfigFile.write(key: "STACKNUDGE_FLOATING_WIDGET", value: chosen.rawValue)
        }
        compactCorner = CompactCorner(rawValue: config["STACKNUDGE_COMPACT_CORNER"] ?? "")
            ?? .topRight
        compactSnap   = ConfigFile.bool(config, "STACKNUDGE_COMPACT_SNAP", default: true)
        compactFreeOrigin = CompactPlacement.parsePosition(config["STACKNUDGE_COMPACT_POS"])
        compactContent = CompactContent(rawValue: config["STACKNUDGE_COMPACT_CONTENT"] ?? "")
            ?? .sessions
        mascot        = MascotKind(rawValue: config["STACKNUDGE_MASCOT"] ?? "") ?? .robot
        theme         = AccentTheme(rawValue: config["STACKNUDGE_THEME"] ?? "") ?? .cyan
        menuBarIcon   = MenuBarIconStyle(rawValue: config[MenuBarIconStyle.configKey] ?? "") ?? .color
        companionSize = CompanionSize(rawValue: config["STACKNUDGE_COMPANION_SIZE"] ?? "") ?? .medium
        companionOutfit = CompanionOutfit(config: config[CompanionOutfit.configKey])
        companionOffered = ConfigFile.bool(config, "STACKNUDGE_COMPANION_OFFERED", default: false)
        companionBadge = ConfigFile.bool(config, "STACKNUDGE_COMPANION_BADGE", default: true)
        compactMode   = chosen == .pill
        let rawAlpha = Double(config["STACKNUDGE_COMPACT_ALPHA"] ?? "") ?? 1.0
        compactAlpha = Self.compactAlphaOptions.min(by: { abs($0 - rawAlpha) < abs($1 - rawAlpha) }) ?? 1.0
        updateChannel = UpdateChannel.from(config: config[UpdateChannel.configKey])
        mcpWritesEnabled = ConfigFile.bool(config, "STACKNUDGE_MCP_WRITES", default: true)
        let rawPerSession = Int(config["STACKNUDGE_EVENTS_PER_SESSION"] ?? "") ?? 5
        eventsPerSession = Self.eventsPerSessionOptions.min(by: { abs($0 - rawPerSession) < abs($1 - rawPerSession) }) ?? 5
    }

    // MARK: - Agent reconciliation

    // Re-scan the on-disk agent configs and surface anything our
    // notify.sh isn't wired into yet. Dismissed agents stay hidden
    // until either the file goes back to "wired" or the dismissal
    // file is deleted.
    func refreshUnwiredAgents() {
        loadDismissedAgents()
        let detected = Bootstrap.unwiredAgents()
        let visible = detected.filter { !dismissedAgents.contains($0.rawValue) }
        if visible != unwiredAgents { unwiredAgents = visible }
    }

    // Wire one agent in-place, then refresh the unwired list so the
    // row disappears immediately on success. Records the agent in
    // recentlyWiredAgents so the Settings view can show a transient
    // "✓ Wired up X" confirmation; cleared after a few seconds.
    func wireSingleAgent(_ agent: BootstrapAgent) {
        do {
            try Bootstrap.wireSingleAgent(agent)
            recentlyWiredAgents.append(agent)
            // Auto-clear so the confirmation doesn't linger forever.
            // Re-dispatching is harmless: each new wire extends the
            // visible window, then the latest scheduler clears the list.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                self?.recentlyWiredAgents.removeAll { $0 == agent }
            }
        } catch {
            FileHandle.standardError.write(Data(
                "stack-nudge: wire \(agent.rawValue) failed: \(error)\n".utf8))
        }
        // Always refresh — even on error the file state may have partly
        // changed and we want the UI to reflect reality.
        refreshUnwiredAgents()
    }

    // Click "Not now" on the banner. Persist to ~/.stack-nudge/
    // dismissed-agents.json so the user isn't pestered next launch.
    // We re-show only if the agent leaves the unwired set (eg user
    // manually adds a hook then deletes it) — see refreshUnwiredAgents.
    func dismissUnwiredAgent(_ agent: BootstrapAgent) {
        dismissedAgents.insert(agent.rawValue)
        saveDismissedAgents()
        refreshUnwiredAgents()
    }

    // Keyboard/click entry points for the banner's two buttons, wiring or
    // dismissing every agent the banner lists. Both snapshot `unwiredAgents`
    // first: wireSingleAgent and dismissUnwiredAgent each re-run
    // refreshUnwiredAgents, which rewrites the array mid-loop.
    func wireAllUnwiredAgents() {
        for agent in unwiredAgents { wireSingleAgent(agent) }
        resetSelectionIfBannerCleared()
    }

    func dismissAllUnwiredAgents() {
        for agent in unwiredAgents { dismissUnwiredAgent(agent) }
        resetSelectionIfBannerCleared()
    }

    // Both banner rows vanish the instant it's actioned, so a stale index would
    // leave the keyboard highlight on whichever row slid up into that slot.
    // Selection stays put if a wire failed and the banner is still showing.
    private func resetSelectionIfBannerCleared() {
        if unwiredAgents.isEmpty { selectedSettingIndex = 0 }
    }

    private static let dismissedAgentsPath =
        "\(NSHomeDirectory())/.stack-nudge/dismissed-agents.json"

    func toggleMute(for session: Session) {
        sessionPersistence.toggleMuted(session)
        objectWillChange.send()
    }

    func isMuted(_ session: Session) -> Bool {
        sessionPersistence.isMuted(session)
    }

    // Unmatched events fall through unmuted — better to notify on
    // something we can't classify than to silently drop it.
    func isSessionMuted(event: NudgeEvent, in sessions: [Session]) -> Bool {
        guard let match = sessions.first(where: { sessionMatches(event: event, session: $0) }) else {
            return false
        }
        return isMuted(match)
    }

    private func loadDismissedAgents() {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: Self.dismissedAgentsPath)),
              let arr  = try? JSONSerialization.jsonObject(with: data) as? [String]
        else { return }
        dismissedAgents = Set(arr)
    }

    private func saveDismissedAgents() {
        let arr = Array(dismissedAgents).sorted()
        guard let data = try? JSONSerialization.data(withJSONObject: arr, options: [.prettyPrinted])
        else { return }
        let url = URL(fileURLWithPath: Self.dismissedAgentsPath)
        // ~/.stack-nudge/ may not yet exist if reconciliation runs before
        // the bootstrap wizard completes. Create the parent on demand.
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: url, options: [.atomic])
    }

    // MARK: - Permissions

    // Probe the runtime grants and record which aren't set yet.
    // Notifications is async, so the ordered list is assembled in its callback
    // (same order the Permissions page renders them). denied and
    // not-yet-determined both count as missing — the panel can't fully
    // function without the grant either way. iTerm2 is the exception: only a
    // denial counts, because an undecided grant is asked for on first focus.
    func refreshPermissions() {
        let accessibility = Permissions.accessibility()
        let automation    = Permissions.automation()
        let iTerm         = Permissions.iTermAutomation()
        Permissions.notifications { [weak self] notifications in
            guard let self else { return }
            var missing: [SettingsPane] = []
            if notifications != .granted { missing.append(.notifications) }
            if accessibility != .granted { missing.append(.accessibility) }
            // One Automation row covers both targets. Unlike that row, an undecided
            // iTerm2 doesn't count as missing here, for the reason above.
            if automation != .granted || iTerm == .denied { missing.append(.automation) }
            if missing != self.missingPermissions { self.missingPermissions = missing }
        }
    }

    func refreshVoiceModelCached() {
        voiceModelCached = Speaker.voiceModelCached()
    }

    func startVoiceModelDownload() {
        guard !voiceModelDownloading else { return }
        voiceModelError = nil
        voiceModelProgress = -1   // indeterminate until first tqdm line
        voiceModelDownloading = true
        voiceModelDownloadProcess = Speaker.downloadVoiceModel(
            progress: { [weak self] value in
                self?.voiceModelProgress = value
            },
            completion: { [weak self] error in
                guard let self else { return }
                self.voiceModelDownloading = false
                self.voiceModelDownloadProcess = nil
                if let error {
                    self.voiceModelError = error.localizedDescription
                    self.voiceModelCached = Speaker.voiceModelCached()
                } else {
                    self.voiceModelProgress = 1
                    self.voiceModelCached = true
                    // Now that the model is present, populate the voice
                    // list so the dropdown is ready when SwiftUI re-renders.
                    self.loadVoices()
                }
            }
        )
    }

    func cancelVoiceModelDownload() {
        voiceModelDownloadProcess?.terminate()
    }

    func loadVoices() {
        // Flip into loading state immediately so the UI shows "Loading…"
        // instead of a stale "Voices unavailable" while the Process call
        // is in flight. Common when called right after a model download.
        voicesLoading = true
        Task.detached(priority: .userInitiated) {
            let names = Self.runStackvoxVoices()
            await MainActor.run { [weak self] in
                self?.voicesAvailable = names
                self?.voicesLoading = false
            }
        }
    }

    private nonisolated static func runStackvoxVoices() -> [String] {
        // Invoke python3 with stackvox as a script argument rather than
        // executing the stackvox script directly. pip stamps an absolute
        // shebang at install time pointing at the build machine's python3
        // path — CI-built bundles end up with /Users/runner/... shebangs
        // that don't exist on user machines, so direct execution fails
        // with "bad interpreter". Calling python3 directly bypasses it.
        let venvBin = "\(NSHomeDirectory())/.stack-nudge/venv/bin"
        let python = "\(venvBin)/python3"
        let stackvox = "\(venvBin)/stackvox"
        guard FileManager.default.isExecutableFile(atPath: python),
              FileManager.default.isReadableFile(atPath: stackvox)
        else { return [] }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = [stackvox, "voices"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do { try task.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return (String(data: data, encoding: .utf8) ?? "")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains(" ") }
    }

    // MARK: - Row movement

    func selectNextRow() {
        guard rowCount > 0 else { return }
        selectedSettingIndex = (selectedSettingIndex + 1) % rowCount
    }

    func selectPrevRow() {
        guard rowCount > 0 else { return }
        selectedSettingIndex = (selectedSettingIndex - 1 + rowCount) % rowCount
    }

    // ⌘↑/↓ — jump to the first / last settings row.

    // MARK: - Cycle / activate

    // Enter: toggles flip, cycle rows step forward, actions fire, hotkey
    // row enters record mode.
    func activate() {
        if selectedRowIsPicker {
            pickingValue.toggle()
            return
        }
        switch selectedRow {
        case .wireAgents:    wireAllUnwiredAgents()
        case .dismissAgents: dismissAllUnwiredAgents()
        case .permissions: actions?.checkPermissions()
        case .update: actions?.beginUpdate()
        case .extensionUpdates: actions?.browseExtensions()
        case .hotkey: startRecordingHotkey()
        case .speakHotkey: startRecordingSpeakHotkey()
        case .downloadVoiceModel:
            // The pre-download row is an action: Enter triggers (or cancels)
            // the model download.
            if voiceModelDownloading { cancelVoiceModelDownload() } else { startVoiceModelDownload() }
        case .connectGithub:    connectGithub()
        case .mcpSetupClients:  openMCPSetupPage()
        case .mcpClient(let client): copyMCPSetup(for: client)
        case .disconnectGithub: disconnectGithub()
        case .editPhrases:      actions?.editPhrases()
        case .browseExtensions: actions?.browseExtensions()
        case .extensionSources: actions?.openExtensionSources()
        // Listed explicitly. This switch ends in `default: applyCycle`, so an
        // omission here is not a build error — it is Enter quietly doing
        // nothing, on the one row whose whole purpose is being opened.
        case .installedExtension(let id): openExtensionPage(id)
        case .integration(let integration): openIntegrationPage(integration)
        // Pickers never get here (see above). A toggle flips; a text key hands
        // its row a field to type in.
        case .extensionSetting(let id, let key):
            guard let declared = extensionConfigKey(id, key) else { return }
            if declared.kind == .toggle { flipExtensionToggle(id, declared) }
            else { beginExtensionTextEdit(id, key) }
        case .extensionUpdate(let id): onUpdateExtension(id)
        // Removing takes ⌘⌫ (see selectedRemovableExtension), never a bare ⏎
        // or Space: it has no confirmation, and those keys flip and pick
        // everywhere else on this page. The footer dims Act here.
        case .extensionRemove: break
        case .checkPermissions: actions?.checkPermissions()
        case .openConfig:       actions?.openConfig()
        case .clearHistory:     actions?.clearEventHistory()
        case .slackPaste:    actions?.pasteSlackSetup()
        case .slackIdentity: actions?.detectSlackUser()
        case .slackTest:     actions?.sendSlackTest()
        case .releaseNotes:     actions?.openReleaseNotes()
        case .checkUpdates:     actions?.checkForUpdates()
        case .uninstall:        actions?.beginUninstall()
        case .quit:             actions?.quit()
        case .openRepo:         openRepository()
        case .companionResetPosition: actions?.resetCompanionPosition()
        case .companionTurnOn:        setFloatingWidget(.companion)
        // Toggles flip on Enter / Space. Value rows never get here: they pick.
        default: applyCycle(forward: true)
        }
    }

    func setMenuBarIcon(_ style: MenuBarIconStyle) {
        menuBarIcon = style
        persistMenuBarIcon(style)
    }

    func cycleForward() {
        guard pickingValue, selectedRowIsPicker else { return }
        applyCycle(forward: true)
    }

    func cycleBackward() {
        guard pickingValue, selectedRowIsPicker else { return }
        applyCycle(forward: false)
    }

    // Whether the selected row is a value picker: Space / ⏎ start and settle
    // picking, and ←/→ step the value in between (cycleForward/cycleBackward
    // gate on both). Every other row acts on Space / ⏎ and ignores the arrows,
    // so → grazing a row on the way into a category can't change anything.
    // Exhaustive over SettingsRow so a new row can't silently inherit the wrong
    // answer.
    var selectedRowIsPicker: Bool {
        switch selectedRow {
        case .wireAgents, .dismissAgents,
             .connectGithub, .disconnectGithub, .editPhrases, .browseExtensions, .extensionSources,
             .installedExtension, .integration, .mcpSetupClients, .mcpClient,
             .checkPermissions, .openConfig,
             .releaseNotes, .checkUpdates, .uninstall, .quit, .clearHistory,
             .slackPaste, .slackIdentity, .slackTest, .openRepo, .companionResetPosition, .companionTurnOn, .none:
            return false
        case .extensionSetting(let id, let key):
            return extensionConfigKey(id, key)?.kind.isPicker ?? false
        case .extensionUpdate, .extensionRemove, .extensionMenuBar:
            return false
        case .banner, .muteWhenFocused, .mute, .tabTitleNames, .pinPanel,
             .keepOpenWhenEmpty, .launchAtLogin, .snapToCorners, .companionBadge,
             .soundEnabled, .voiceEnabled,
             .quotaTracking, .quotaAlerts, .showRemaining,
             .githubLinks, .githubActivity, .teamReviews, .hideShipped, .eventHistory,
             .slackEnabled, .slackDetail, .slackStop, .awayLock, .extensionActions, .mcpWrites:
            return false
        case .permissions, .update, .extensionUpdates, .hotkey, .speakHotkey, .downloadVoiceModel:
            return false
        case .muteDuration, .remindUnanswered, .stalledSessions,
             .floatingWidget, .widgetCorner, .widgetOpacity, .widgetContent, .mascot, .theme, .menuBarIcon, .companionSize, .companionOutfit, .companionPreviewPose,
             .agentDoneSound, .permissionSound,
             .voice, .voiceSpeed,
             .alertThreshold, .pollFrequency,
             .contextAlert, .piApiBudget, .piLocalBudget,
             .historyPerSession,
             .slackIdle, .updateChannel:
            return true
        }
    }

    // Settings rows and the companion's menu both land here, so each choice is
    // saved one way. Called with the panel open (Settings, the post-update
    // offer), so the panel stays open as the pill expands back or gives way to
    // the companion.
    func setFloatingWidget(_ choice: FloatingWidget) {
        companionEnabled = choice == .companion
        widgetPreferred = choice == .pill
        ConfigFile.write(key: "STACKNUDGE_FLOATING_WIDGET", value: choice.rawValue)
        compactMode = choice == .pill
        compactExpanded = compactMode
    }

    // Existing installs see the companion offered once, after an update; new
    // installs already start with it on.
    var showCompanionOffer: Bool { !companionEnabled && !companionOffered }

    func acceptCompanionOffer() {
        markCompanionOffered()
        setFloatingWidget(.companion)
        postUpdateFocus = .gotIt
    }

    func markCompanionOffered() {
        guard !companionOffered else { return }
        companionOffered = true
        ConfigFile.write(key: "STACKNUDGE_COMPANION_OFFERED", value: "true")
    }

    func setCompanionSize(_ size: CompanionSize) {
        companionSize = size
        ConfigFile.write(key: "STACKNUDGE_COMPANION_SIZE", value: size.rawValue)
    }

    func setCompanionOutfit(_ outfit: CompanionOutfit) {
        companionOutfit = outfit
        ConfigFile.write(key: CompanionOutfit.configKey, value: outfit.rawValue)
    }

    // Shared by Settings row 11 and the Usage tab's 'p' keystroke. On
    // pause, drop the cached snapshot so the Usage tab doesn't sit on
    // stale data; on resume, the caller is responsible for kicking off
    // an immediate probe (so the user sees fresh data right after the
    // shortcut, not after the next scheduled tick).
    func toggleQuotaTracking() {
        quotaTrackingEnabled.toggle()
        ConfigFile.write(key: "STACKNUDGE_QUOTA_TRACKING",
                         value: quotaTrackingEnabled ? "true" : "false")
        if !quotaTrackingEnabled {
            quota = nil
            quotaLastUpdated = nil
            quotaClaudeLastUpdated = nil
            quotaErrors.removeAll()
        }
    }

    func toggleKeepOpenWhenEmpty() {
        keepOpenWhenEmpty.toggle()
        ConfigFile.write(key: "STACKNUDGE_KEEP_OPEN_WHEN_EMPTY",
                         value: keepOpenWhenEmpty ? "true" : "false")
    }

    // Persist a new free-placement origin for the pill. Called by
    // PanelController after a free-mode drop (already clamped to screen).
    func setCompactFreeOrigin(_ p: CGPoint) {
        compactFreeOrigin = p
        ConfigFile.write(key: "STACKNUDGE_COMPACT_POS",
                         value: CompactPlacement.formatPosition(p))
    }

    // Settings "GitHub PR links" toggle. Persists STACKNUDGE_GITHUB; on enable
    // kicks an immediate PR fetch so chips appear without waiting for the next
    // tab visit, on disable drops cached PR state so chips revert to the local
    // outcome.
    // Whether the gh login is in use. `gh auth status` checks its token with
    // github.com, so it runs off main, where a slow network can't freeze the
    // panel, and only once PR links or activity is on: nobody who never
    // turned GitHub on has it contacted (PRIVACY.md). `then` runs on main
    // with the answer applied.
    func refreshGitHubCLILogin(then: (() -> Void)? = nil) {
        guard githubUseGH, githubLinkingEnabled || githubActivityEnabled else {
            applyGitHubCLILogin(false)
            then?()
            return
        }
        let check = checkGitHubCLILogin
        let toMain = runOnMain
        runOffMain { [weak self] in
            let loggedIn = check()
            toMain {
                self?.applyGitHubCLILogin(loggedIn)
                then?()
            }
        }
    }

    private func applyGitHubCLILogin(_ loggedIn: Bool) {
        if githubUsesCLILogin != loggedIn { githubUsesCLILogin = loggedIn }
        let signedIn = loggedIn || githubToken() != nil
        if githubSignedIn != signedIn { githubSignedIn = signedIn }
    }

    // This app's own binary, which every client's setup points at.
    static var mcpBinaryPath: String {
        Bundle.main.executablePath ?? "\(NSHomeDirectory())/Applications/StackNudge.app/Contents/MacOS/stack-nudge"
    }

    // The clients whose config has stack-nudge, as last read, and the one
    // whose setup was just copied.
    @Published var mcpConfiguredClients: Set<MCPClient> = []
    @Published var mcpCopiedClient: MCPClient?

    // A few small file reads, done when the MCP pages are shown, so a client
    // set up since (by pasting what was copied) is ticked on the way back.
    func refreshMCPClients() {
        let configured = MCPClient.configured(claudeDirs: claudeLogins.map(\.configDir),
                                              codexHomes: codexLogins.map(\.codexHome))
        if configured != mcpConfiguredClients { mcpConfiguredClients = configured }
    }

    func copyMCPSetup(for client: MCPClient) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(client.setup(binary: Self.mcpBinaryPath), forType: .string)
        mcpCopiedClient = client
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            if self?.mcpCopiedClient == client { self?.mcpCopiedClient = nil }
        }
    }

    func setUpdateChannel(_ channel: UpdateChannel) {
        guard channel != updateChannel else { return }
        updateChannel = channel
        ConfigFile.write(key: UpdateChannel.configKey, value: channel.rawValue)
        updateAvailable = nil
        updateReleaseNotes = nil
        onUpdateChannelChanged?()
    }

    func toggleGithubLinking() {
        githubLinkingEnabled.toggle()
        ConfigFile.write(key: "STACKNUDGE_GITHUB",
                         value: githubLinkingEnabled ? "true" : "false")
        if githubLinkingEnabled {
            // The gh login isn't known until a GitHub feature is on, so ask
            // before deciding whether a sign-in is needed at all.
            refreshGitHubCLILogin { [weak self] in
                guard let self, self.githubLinkingEnabled else { return }
                if self.githubSignedIn { self.refreshPullRequestsNow?() } else { self.startGithubSignIn?() }
            }
        } else {
            pullRequestByBranch = [:]
            githubSignIn = .idle
        }
    }

    private func applyCycle(forward: Bool) {
        switch selectedRow {
        case .banner:
            bannerEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_BANNER", value: bannerEnabled ? "true" : "false")
        case .muteWhenFocused:
            muteWhenFocused.toggle()
            ConfigFile.write(key: "STACKNUDGE_MUTE_WHEN_FOCUSED", value: muteWhenFocused ? "true" : "false")
        case .tabTitleNames:
            tabTitleNames.toggle()
            ConfigFile.write(key: "STACKNUDGE_TAB_TITLE_NAMES", value: tabTitleNames ? "true" : "false")
        case .mute:
            // Action row: Enter / Space toggle the timed global mute.
            // Nothing persists — the controller owns the expiry timer + the
            // menu-bar badge (muteFor / resumeNotifications). Uses the current
            // default duration, same as the header bell and the M shortcut.
            if isMuted { actions?.resumeNotifications() } else { actions?.muteFor(muteDurationMinutes) }
        case .muteDuration:
            let list = Self.muteDurationOptions
            let idx = list.firstIndex(of: muteDurationMinutes) ?? 1
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            muteDurationMinutes = list[next]
            ConfigFile.write(key: "STACKNUDGE_MUTE_DURATION_MIN", value: String(muteDurationMinutes))
        case .remindUnanswered:
            let list = AttentionPolicy.reminderMinuteOptions
            let idx = list.firstIndex(of: remindMinutes) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            remindMinutes = list[next]
            ConfigFile.write(key: "STACKNUDGE_REMIND_MIN", value: String(remindMinutes))
        case .stalledSessions:
            let list = AttentionPolicy.stalledMinuteOptions
            let idx = list.firstIndex(of: stalledMinutes) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            stalledMinutes = list[next]
            ConfigFile.write(key: "STACKNUDGE_STALLED_MIN", value: String(stalledMinutes))
            // Clearing the threshold must clear the flags too — nothing else
            // recomputes them once the tick stops evaluating.
            if stalledMinutes == 0 { stalledSessionKeys = [] }
        case .pinPanel:
            panelPinned.toggle()
            ConfigFile.write(key: "STACKNUDGE_PANEL_PIN", value: panelPinned ? "true" : "false")
            // Pin + Widget: Pin wins. Toggling Pin on from the widget pill
            // should bring the full panel forward so the user sees what
            // they just pinned.
            if panelPinned, compactMode, !compactExpanded {
                compactExpanded = true
            }
        case .keepOpenWhenEmpty:
            toggleKeepOpenWhenEmpty()
        case .launchAtLogin:
            // Optimistic UI flip; revert if launchctl fails so the toggle
            // never reports a state that disagrees with the plist on disk.
            let target = !launchAtLogin
            launchAtLogin = target
            do {
                try Bootstrap.setLaunchAtLogin(target)
            } catch {
                launchAtLogin = !target
                FileHandle.standardError.write(Data(
                    "stack-nudge: setLaunchAtLogin(\(target)) failed: \(error)\n".utf8))
            }
        case .floatingWidget:
            // Stepping to Pill sets compactExpanded so the panel stays open at
            // full size; the pill only appears when the user dismisses. Leaving
            // it clears the flag so the next layout commits the saved
            // full-panel frame cleanly.
            let list = FloatingWidget.allCases
            let idx = list.firstIndex(of: floatingWidget) ?? 0
            setFloatingWidget(list[forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count])
        case .snapToCorners:
            compactSnap.toggle()
            ConfigFile.write(key: "STACKNUDGE_COMPACT_SNAP",
                             value: compactSnap ? "true" : "false")
        case .widgetCorner:
            let list = CompactCorner.allCases
            let idx = list.firstIndex(of: compactCorner) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            compactCorner = list[next]
            ConfigFile.write(key: "STACKNUDGE_COMPACT_CORNER", value: compactCorner.rawValue)
        case .widgetOpacity:
            let list = Self.compactAlphaOptions
            let idx = list.firstIndex(of: compactAlpha) ?? (list.count - 1)
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            compactAlpha = list[next]
            ConfigFile.write(key: "STACKNUDGE_COMPACT_ALPHA", value: String(format: "%.2f", compactAlpha))
        case .widgetContent:
            let list = CompactContent.allCases
            let idx = list.firstIndex(of: compactContent) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            compactContent = list[next]
            ConfigFile.write(key: "STACKNUDGE_COMPACT_CONTENT", value: compactContent.rawValue)
        case .mascot:
            let list = MascotKind.allCases
            let idx = list.firstIndex(of: mascot) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            mascot = list[next]
            ConfigFile.write(key: "STACKNUDGE_MASCOT", value: mascot.rawValue)
        case .companionBadge:
            companionBadge.toggle()
            ConfigFile.write(key: "STACKNUDGE_COMPANION_BADGE", value: companionBadge ? "true" : "false")
        case .companionPreviewPose:
            let list: [SkinMode?] = [nil] + SkinMode.allCases.map { Optional($0) }
            let idx = list.firstIndex { $0 == companionPreviewPose } ?? 0
            companionPreviewPose = list[forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count]
        case .companionSize:
            let list = CompanionSize.allCases
            let idx = list.firstIndex(of: companionSize) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            setCompanionSize(list[next])
        case .companionOutfit:
            let list = CompanionOutfit.all
            let idx = list.firstIndex(of: companionOutfit) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            setCompanionOutfit(list[next])
        case .theme:
            let list = AccentTheme.allCases
            let idx = list.firstIndex(of: theme) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            theme = list[next]
            ConfigFile.write(key: "STACKNUDGE_THEME", value: theme.rawValue)
        case .menuBarIcon:
            let list = MenuBarIconStyle.allCases
            let idx = list.firstIndex(of: menuBarIcon) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            setMenuBarIcon(list[next])
        case .soundEnabled:
            soundEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_SOUND", value: soundEnabled ? "true" : "false")
        case .agentDoneSound:
            soundStop = step(soundStop, in: Self.macSounds, forward: forward, key: "STACKNUDGE_SOUND_STOP", preview: true)
        case .permissionSound:
            soundPermission = step(soundPermission, in: Self.macSounds, forward: forward, key: "STACKNUDGE_SOUND_PERMISSION", preview: true)
        case .voiceEnabled:
            voiceEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_VOICE", value: voiceEnabled ? "true" : "false")
        case .voice:
            // Only reachable when the model is cached (otherwise the row is
            // .downloadVoiceModel), so there's no download branch here.
            guard !voicesLoading, !voicesAvailable.isEmpty else { return }
            voice = step(voice, in: voicesAvailable, forward: forward, key: "STACKNUDGE_VOICE_NAME", preview: false)
            let phrase = Self.voicePreviewPhrases.randomElement() ?? "Hello."
            Speaker.speak(phrase, voice: voice, speed: String(format: "%.2f", voiceSpeed))
        case .voiceSpeed:
            let next = forward ? voiceSpeed + Self.speedStep : voiceSpeed - Self.speedStep
            voiceSpeed = max(Self.speedMin, min(Self.speedMax, (next * 100).rounded() / 100))
            ConfigFile.write(key: "STACKNUDGE_VOICE_SPEED", value: String(format: "%.2f", voiceSpeed))
        case .quotaTracking:
            toggleQuotaTracking()
        case .quotaAlerts:
            quotaAlertsEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_QUOTA_ALERTS", value: quotaAlertsEnabled ? "true" : "false")
        case .alertThreshold:
            let list = Self.quotaThresholds
            let idx = list.firstIndex(of: quotaAlertThreshold) ?? 2
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            quotaAlertThreshold = list[next]
            ConfigFile.write(key: "STACKNUDGE_QUOTA_THRESHOLD", value: String(quotaAlertThreshold))
        case .piApiBudget:
            setPiBudget(apiDaily: Self.stepBudget(piApiBudgetDaily, forward: forward),
                        localDaily: piLocalBudgetDaily)
            ConfigFile.write(key: "STACKNUDGE_PI_API_BUDGET", value: String(piApiBudgetDaily))
        case .piLocalBudget:
            setPiBudget(apiDaily: piApiBudgetDaily,
                        localDaily: Self.stepBudget(piLocalBudgetDaily, forward: forward))
            ConfigFile.write(key: "STACKNUDGE_PI_LOCAL_BUDGET", value: String(piLocalBudgetDaily))
        case .pollFrequency:
            let list = Self.quotaPollMinuteOptions
            let idx = list.firstIndex(of: quotaPollMinutes) ?? 2
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            quotaPollMinutes = list[next]
            ConfigFile.write(key: "STACKNUDGE_USAGE_POLL_MIN", value: String(quotaPollMinutes))
        case .contextAlert:
            let list = Self.contextAlertThresholdOptions
            let idx = list.firstIndex(of: contextAlertThresholdK) ?? 0
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            contextAlertThresholdK = list[next]
            ConfigFile.write(key: "STACKNUDGE_CONTEXT_ALERT_THRESHOLD", value: String(contextAlertThresholdK))
        case .showRemaining:
            quotaShowRemaining.toggle()
            ConfigFile.write(key: "STACKNUDGE_QUOTA_SHOW_REMAINING", value: quotaShowRemaining ? "true" : "false")
        case .awayLock:
            awayLock.toggle()
            ConfigFile.write(key: "STACKNUDGE_AWAY_LOCK", value: awayLock ? "true" : "false")
        case .extensionActions:
            extensionActionsEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_EXTENSION_ACTIONS", value: extensionActionsEnabled ? "true" : "false")
        case .githubLinks:
            toggleGithubLinking()
        case .githubActivity:
            githubActivityEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_GITHUB_ACTIVITY", value: githubActivityEnabled ? "true" : "false")
            refreshGitHubCLILogin()
        case .teamReviews:
            setGithubTeamReviews(!githubTeamReviews)
        case .hideShipped:
            toggleHideShipped()
        case .slackEnabled:
            slackEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_SLACK", value: slackEnabled ? "true" : "false")
        case .slackIdle:
            let list = SlackDelivery.idleMinuteOptions
            let idx = list.firstIndex(of: slackIdleMinutes) ?? 1
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            slackIdleMinutes = list[next]
            ConfigFile.write(key: "STACKNUDGE_SLACK_IDLE_MIN", value: String(slackIdleMinutes))
        case .slackDetail:
            slackIncludeDetail.toggle()
            ConfigFile.write(key: "STACKNUDGE_SLACK_DETAIL",
                             value: slackIncludeDetail ? "true" : "false")
        case .slackStop:
            slackNotifyOnStop.toggle()
            ConfigFile.write(key: "STACKNUDGE_SLACK_STOP",
                             value: slackNotifyOnStop ? "true" : "false")
        case .eventHistory:
            eventHistoryEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_EVENT_HISTORY",
                             value: eventHistoryEnabled ? "true" : "false")
            actions?.applyEventHistorySetting()
        case .historyPerSession:
            let list = Self.eventsPerSessionOptions
            let idx = list.firstIndex(of: eventsPerSession) ?? 1
            let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
            eventsPerSession = list[next]
            ConfigFile.write(key: "STACKNUDGE_EVENTS_PER_SESSION", value: String(eventsPerSession))
        case .updateChannel:
            setUpdateChannel(updateChannel == .stable ? .nightly : .stable)
        case .mcpWrites:
            mcpWritesEnabled.toggle()
            ConfigFile.write(key: "STACKNUDGE_MCP_WRITES", value: mcpWritesEnabled ? "true" : "false")
        // Action rows have nothing to cycle, and activate() handles each of
        // them before it gets here.
        case .wireAgents, .dismissAgents, .permissions, .update, .extensionUpdates,
             .hotkey, .speakHotkey, .downloadVoiceModel,
             .connectGithub, .disconnectGithub, .editPhrases, .browseExtensions, .extensionSources,
             .installedExtension, .integration, .mcpSetupClients, .mcpClient,
             .checkPermissions, .openConfig,
             .releaseNotes, .checkUpdates, .uninstall, .quit, .clearHistory,
             .slackPaste, .slackIdentity, .slackTest, .openRepo, .companionResetPosition, .companionTurnOn, .none:
            break
        case .extensionSetting(let id, let key):
            stepExtensionPick(id, key, forward: forward)
        case .extensionMenuBar(let id):
            toggleMenuBarExtension(id)
        case .extensionUpdate, .extensionRemove:
            break
        }
    }

    // MARK: - Extension Settings pages

    // The row's secondary line: the manifest's help for the key, which is
    // the one place an extension gets to say what a setting means.
    func extensionRowDetail(_ id: String, _ key: String) -> String? {
        guard let help = extensionConfigKey(id, key)?.help?.trimmingCharacters(in: .whitespacesAndNewlines),
              !help.isEmpty else { return nil }
        return help
    }

    func extensionConfigKey(_ id: String, _ key: String) -> ExtensionManifest.ConfigKey? {
        extensionSettingsPages.first { $0.id == id }?.keys.first { $0.key == key }
    }

    // The empty string stands for "unset" in a picker's list: the entry that
    // removes the key, offered only when the manifest gave no default to show.
    static let unsetValue = ""

    // What a picker steps through: the declared or offered values, with the
    // saved one always among them, and "unset" first when nothing else would
    // describe a key that isn't set.
    func extensionPickerOptions(_ id: String, _ declared: ExtensionManifest.ConfigKey) -> [ConfigOption] {
        let saved = extensionConfigValues[declared.key]
        let options = declared.kind.options(offered: extensionChoices[id]?[declared.key] ?? [],
                                            saved: saved)
        guard declared.defaultValue == nil else { return options }
        let unset = declared.kind == .dynamic ? "Not set" : "Default"
        return [ConfigOption(value: Self.unsetValue, label: unset)] + options
    }

    // The row's trailing text: the value being picked while it is, otherwise
    // the saved one (or the default the manifest names), by its label.
    func extensionValueLabel(_ id: String, _ key: String) -> String {
        guard let declared = extensionConfigKey(id, key) else { return "" }
        let value: String
        if let pick = extensionPick, pick.id == id, pick.key == key { value = pick.value }
        else { value = extensionConfigValues[key] ?? declared.defaultValue ?? Self.unsetValue }
        switch declared.kind {
        case .toggle:
            return value == "true" ? "On" : "Off"
        case .text:
            return value
        case .choice, .number:
            return extensionPickerOptions(id, declared).first { $0.value == value }?.label ?? value
        // A service's labels carry live detail (a signal strength) that is
        // for choosing; once chosen, the row shows the value itself.
        case .dynamic:
            let picking = extensionPick?.id == id && extensionPick?.key == key
            let option = extensionPickerOptions(id, declared).first { $0.value == value }
            return picking ? (option?.label ?? value) : (value == Self.unsetValue ? (option?.label ?? "") : value)
        }
    }

    private func currentExtensionValue(_ declared: ExtensionManifest.ConfigKey) -> String {
        extensionConfigValues[declared.key] ?? declared.defaultValue ?? Self.unsetValue
    }

    private func beginExtensionPick() {
        guard case .extensionSetting(let id, let key)? = selectedRow,
              let declared = extensionConfigKey(id, key), declared.kind.isPicker else { return }
        extensionPick = ExtensionPick(id: id, key: key, value: currentExtensionValue(declared))
    }

    private func stepExtensionPick(_ id: String, _ key: String, forward: Bool) {
        guard var pick = extensionPick, pick.id == id, pick.key == key,
              let declared = extensionConfigKey(id, key) else { return }
        let list = extensionPickerOptions(id, declared).map(\.value)
        guard !list.isEmpty else { return }
        let next: Int
        if let idx = list.firstIndex(of: pick.value) {
            next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
        } else {
            next = forward ? 0 : list.count - 1
        }
        pick.value = list[next]
        extensionPick = pick
    }

    // Writes the picked value, if it changed and is one the key may hold.
    // Settling where it started writes nothing, so opening a picker and
    // closing it again doesn't make the extension reconfigure.
    private func settleExtensionPick() {
        guard let pick = extensionPick else { return }
        extensionPick = nil
        guard let declared = extensionConfigKey(pick.id, pick.key),
              pick.value != currentExtensionValue(declared) else { return }
        if pick.value == Self.unsetValue {
            saveExtensionValue(pick.id, pick.key, nil)
            return
        }
        // The list only ever holds acceptable values, but the service's offer
        // can change between the step and the settle, and a saved value that
        // is merely still shown is fine to keep.
        let offered = extensionChoices[pick.id]?[pick.key] ?? []
        guard declared.kind.accepts(pick.value, offered: offered)
                || pick.value == extensionConfigValues[pick.key] else { return }
        saveExtensionValue(pick.id, pick.key, pick.value)
    }

    // Moving off the Update row that asked, or out of Settings, withdraws
    // the question, as moving off the row does in the browser.
    private func dropUpdateConfirmationIfLeft() {
        guard let id = extensionConfirming else { return }
        if mode == .settings, selectedRow == .extensionUpdate(id) { return }
        // In the browser its own selection rule applies; only the way into it
        // (a mode change) drops one asked on the page.
        if mode == .extensions, !modeJustChanged { return }
        onCancelUpdateConfirmation()
    }

    func beginExtensionTextEdit(_ id: String, _ key: String) {
        extensionTextEdit = ExtensionPick(id: id, key: key, value: extensionConfigValues[key] ?? "")
        extensionTextProblem = nil
        extensionTextFocusRequests += 1
    }

    func updateExtensionTextEdit(_ value: String) {
        guard var edit = extensionTextEdit, edit.value != value else { return }
        edit.value = value
        extensionTextEdit = edit
        extensionTextProblem = nil
    }

    // ⏎ in the field. Checked as the config page always checked it: no line
    // breaks or control characters, https only for an address, and a typed
    // key's value must be one of its options. Empty unsets the key. Returns
    // whether it was saved, so the field can keep focus when it wasn't.
    @discardableResult
    func commitExtensionTextEdit() -> Bool {
        guard let edit = extensionTextEdit, let declared = extensionConfigKey(edit.id, edit.key) else {
            extensionTextEdit = nil
            return true
        }
        if let problem = ExtensionConfigValue.problem(with: edit.value) {
            extensionTextProblem = problem
            return false
        }
        let value = edit.value.trimmingCharacters(in: .whitespaces)
        if let problem = ExtensionConfigValue.problem(
            with: value, for: declared, offered: extensionChoices[edit.id]?[edit.key] ?? [],
            saved: extensionConfigValues[edit.key]) {
            extensionTextProblem = problem
            return false
        }
        extensionTextEdit = nil
        extensionTextProblem = nil
        let next: String? = value.isEmpty ? nil : value
        if next != extensionConfigValues[edit.key] { saveExtensionValue(edit.id, edit.key, next) }
        return true
    }

    func cancelExtensionTextEdit() {
        extensionTextEdit = nil
        extensionTextProblem = nil
    }

    private func flipExtensionToggle(_ id: String, _ declared: ExtensionManifest.ConfigKey) {
        let on = currentExtensionValue(declared) == "true"
        saveExtensionValue(id, declared.key, on ? "false" : "true")
    }

    // The same write the config page makes, then the same notice to the host.
    private func saveExtensionValue(_ id: String, _ key: String, _ value: String?) {
        // Every value here came from an option list, but the list came from a
        // manifest or a service, so it is checked again on the way out.
        if let value, ConfigFile.containsLineBreak(value) { return }
        persistExtensionValue(key, value)
        extensionConfigValues[key] = value
        onExtensionConfigChanged(id)
    }

    private func step(_ current: String, in list: [String], forward: Bool, key: String, preview: Bool) -> String {
        guard !list.isEmpty else { return current }
        let idx = list.firstIndex(of: current) ?? 0
        let next = forward ? (idx + 1) % list.count : (idx - 1 + list.count) % list.count
        let value = list[next]
        ConfigFile.write(key: key, value: value)
        if preview { NSSound(named: NSSound.Name(value))?.play() }
        return value
    }

    // MARK: - Hotkey recording

    func startRecordingHotkey() {
        recordingHotkey = true
        hotkeyError = nil
    }

    func cancelRecordingHotkey() {
        recordingHotkey = false
    }

    func commitHotkey(_ spec: String) {
        // Try to register first; only persist if it took. Failing means the
        // combo was rejected by the OS (already-registered global, malformed,
        // etc.) — keep the previous one and surface a message to the user.
        guard let setHotkey, setHotkey(spec) else {
            hotkeyError = "‘\(spec)’ is unavailable — already bound by another app"
            recordingHotkey = false
            return
        }
        hotkeyError = nil
        hotkeyDisplay = spec
        ConfigFile.write(key: "STACKNUDGE_PANEL_HOTKEY", value: spec)
        recordingHotkey = false
    }

    func startRecordingSpeakHotkey() {
        recordingSpeakHotkey = true
        speakHotkeyError = nil
    }

    func cancelRecordingSpeakHotkey() {
        recordingSpeakHotkey = false
    }

    func commitSpeakHotkey(_ spec: String) {
        guard let setSpeakHotkey, setSpeakHotkey(spec) else {
            speakHotkeyError = "‘\(spec)’ is unavailable — already bound by another app"
            recordingSpeakHotkey = false
            return
        }
        speakHotkeyError = nil
        speakHotkeyDisplay = spec
        ConfigFile.write(key: "STACKNUDGE_SPEAK_HOTKEY", value: spec)
        recordingSpeakHotkey = false
    }
}

// A tab an extension contributes. Identity and label only — the document it
// renders arrives separately, so a tab can exist before its first fetch.
struct ExtensionTab: Equatable, Identifiable {
    let id: String
    let label: String
}

// Settings grouped by subject. The old sections named control types rather than
// subjects — "Toggles" held ten rows spanning notifications, panel behaviour and
// session naming, while "Hotkey" was a category of one.
//
// The built-in categories, plus one per installed extension that asked for a
// Settings page (`"surfaces": ["settings"]`). Those come after every built-in
// one, in install order, and are listed by PanelNav.settingsCategories, since
// only nav knows what is installed. `allCases` is the built-in ones alone.
enum SettingsCategory: Hashable, CaseIterable {
    case notifications, voice, appearance, companion, usage, integrations, extensions, mcp, panel, events,
         actions, about
    // One extension's page, a level below Extensions. Not in the sidebar.
    case extensionPage(String)
    // One integration's page, a level below Integrations. Not in the sidebar.
    case integrationPage(Integration)
    // The clients stack-nudge's MCP server can be added to, a level below MCP.
    // Not in the sidebar.
    case mcpSetupPage

    static let allCases: [SettingsCategory] = [
        .notifications, .voice, .appearance, .companion, .usage, .integrations, .extensions,
        .mcp, .panel, .events, .actions, .about,
    ]

    // Kept short: the sidebar is ~120pt. An extension's page is titled by its
    // name, which PanelNav.label(for:) knows; this falls back to the id.
    var label: String {
        switch self {
        case .notifications: return "Notifications"
        case .voice:         return "Voice"
        case .appearance:    return "Appearance"
        case .companion:     return "Companion"
        case .usage:         return "Usage"
        case .integrations:  return "Integrations"
        case .extensions:    return "Extensions"
        case .mcp:           return "MCP"
        case .mcpSetupPage:  return "Set up for"
        case .panel:         return "Panel"
        case .events:        return "Events"
        case .actions:       return "Actions"
        case .about:         return "About"
        case .extensionPage(let id): return id
        case .integrationPage(let integration): return integration.name
        }
    }
}

// An installed extension's Settings page: what nav needs to draw its rows,
// rebuilt from the host whenever discovery runs.
struct ExtensionSettingsPage: Equatable {
    let id: String
    let name: String
    let keys: [ExtensionManifest.ConfigKey]
    // What it was granted, in plain words, for the "Allowed" line.
    var allowed: [String] = []
    // Where it appears besides this page: "Tab ⌘3", "Tab", or nil for none.
    var tab: String? = nil
    // It can focus a session or open the panel, so the actions setting shows here.
    var usesActions: Bool = false
    // It has a badge the widget may show, so the menu bar can too.
    var hasGlance = false
}

// The words a person reads for each capability, on an extension's page.
extension ExtensionCapability {
    var plainWords: String {
        switch self {
        case .bluetooth:      return "Bluetooth"
        case .localnetwork:   return "Find and connect to Macs on your network"
        case .signalPresence: return "Lock the Mac when you're away"
        case .eventIdle:      return "Know how long the Mac has been idle"
        case .eventPanel:     return "Know when the panel opens"
        case .eventSession:   return "See agent sessions"
        case .eventNudge:     return "Read nudges, including prompt text"
        case .feed:           return "Post to the event feed"
        case .mcp:            return "Offer tools and events to AI agents"
        case .eventSettings:  return "Know when a setting changes"
        case .eventUsage:     return "See usage updates"
        case .eventGitHub:    return "See your open pull requests"
        case .sessionFocus:   return "Focus agent sessions"
        case .panelOpen:      return "Open the panel"
        case .sessionDeliver: return "Write notes you pass on into your agent sessions"
        }
    }

    // The same, as the object of "Asks for:" in the install confirmation.
    var askingWords: String {
        switch self {
        case .bluetooth:      return "Bluetooth"
        case .localnetwork:   return "finding and connecting to Macs on your network"
        case .signalPresence: return "locking the Mac when you're away"
        case .eventIdle:      return "knowing how long the Mac has been idle"
        case .eventPanel:     return "knowing when the panel opens"
        case .eventSession:   return "seeing agent sessions"
        case .eventNudge:     return "reading nudges, including prompt text"
        case .feed:           return "posting to the event feed"
        case .mcp:            return "offering tools and events to AI agents"
        case .eventSettings:  return "knowing when a setting changes"
        case .eventUsage:     return "seeing usage updates"
        case .eventGitHub:    return "seeing your open pull requests"
        case .sessionFocus:   return "focusing agent sessions"
        case .panelOpen:      return "opening the panel"
        case .sessionDeliver: return "writing notes you pass on into your agent sessions"
        }
    }
}

// The short status on the right of an Extensions list row. Pure, so each
// precedence is testable: a pending update says so first, since it is the one
// thing there to act on; then a refusal; then what a service is doing (the
// presence holder says Present or Away, which is what it's for); then where a
// view extension's tab is.
enum ExtensionListStatus {
    static func text(refused: Bool, update: String?, isService: Bool, serviceState: String?,
                     holdsPresence: Bool, isAway: Bool, tab: String?) -> String {
        if let update { return "Update \(update)" }
        if refused { return "Not loaded" }
        if isService {
            if holdsPresence, serviceState == "Running" { return isAway ? "Away" : "Present" }
            return serviceState ?? "Stopped"
        }
        return tab ?? ""
    }
}
