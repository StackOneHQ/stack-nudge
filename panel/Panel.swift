import AppKit
import Combine
import SwiftUI
import UserNotifications

protocol PanelKeyDelegate: AnyObject {
    func panelHandlesKey(_ event: NSEvent) -> Bool
    // Keys that mean the same thing on every page, offered before the first
    // responder sees them. `fieldEditor` is set while a text field has focus.
    func panelHandlesGlobalKey(_ event: NSEvent, fieldEditor: NSTextView?) -> Bool
}

private enum KeyCode {
    static let escape:    UInt16 = 53
    static let upArrow:   UInt16 = 126
    static let downArrow: UInt16 = 125
    static let leftArrow: UInt16 = 123
    static let rightArrow: UInt16 = 124
    static let returnKey: UInt16 = 36
    static let numpadEnter: UInt16 = 76
    static let space:     UInt16 = 49
    static let tab:       UInt16 = 48
    static let oKey:      UInt16 = 31
    static let tKey:      UInt16 = 17
    static let sKey:      UInt16 = 1
    static let rKey:      UInt16 = 15
    static let delete:    UInt16 = 51
    static let forwardDelete: UInt16 = 117
    static let comma:     UInt16 = 43
    static let one:       UInt16 = 18
    static let two:       UInt16 = 19
    static let three:     UInt16 = 20
    static let four:      UInt16 = 21
    static let five:      UInt16 = 23
    static let six:       UInt16 = 22
    static let seven:     UInt16 = 26
    static let eight:     UInt16 = 28
    static let nine:      UInt16 = 25
    static let nKey:      UInt16 = 45
    static let pKey:      UInt16 = 35
    static let mKey:      UInt16 = 46
    static let wKey:      UInt16 = 13
    static let hKey:      UInt16 = 4
    static let aKey:      UInt16 = 0
    static let cKey:      UInt16 = 8
    static let fKey:      UInt16 = 3
    static let uKey:      UInt16 = 32
    static let slash:     UInt16 = 44
}

// Floating, non-activating panel. Shown via global hotkey; receives key
// events without activating the parent app, so the user's editor stays
// frontmost in the system sense while the panel captures keystrokes.
final class FloatingPanel: NSPanel {

    weak var keyDelegate: PanelKeyDelegate?

    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .resizable, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        self.level = .floating
        self.isFloatingPanel = true
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hidesOnDeactivate = false
        self.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        self.isMovableByWindowBackground = false
        self.isReleasedWhenClosed = false
        self.hasShadow = true
        // borderless + resizable: no visible chrome but mouse-drag on edges
        // still works (standard Mac borderless-but-resizable pattern).
        // contentMinSize keeps the layout from breaking; no max — let users
        // expand to whatever fits their workflow.
        self.contentMinSize = NSSize(width: 560, height: 260)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if let delegate = keyDelegate, delegate.panelHandlesKey(event) {
            return
        }
        super.keyDown(with: event)
    }

    // keyDown only gets what the first responder declines, so a focused text
    // field would otherwise take Esc and ⌘←/→ for itself. sendEvent runs before
    // the field editor does, which is what lets those keys mean one thing
    // whether or not a field has focus.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let delegate = keyDelegate {
            if delegate.panelHandlesGlobalKey(event, fieldEditor: fieldEditor) { return }
        }
        super.sendEvent(event)
    }

    // The editor of whichever text field has focus, or nil when none does.
    var fieldEditor: NSTextView? {
        (firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil }
    }
}

// Widths of the tab strip's scroller and of the tabs inside it. Two keys rather
// than one because the answer is a comparison of the two, and a single key would
// have the last writer win.
private struct TabsContentWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct TabsViewportWidth: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct PanelContentView: View {

    @ObservedObject var store: EventStore
    @ObservedObject var sessions: SessionStore
    @ObservedObject var nav: PanelNav
    @ObservedObject var phrases: PhrasesViewModel
    let permissions: PermissionsModel
    @ObservedObject var extensions: ExtensionHost
    @ObservedObject var extensionCatalog: ExtensionCatalog
    // Navigating into an extension's own configuration builds a model that
    // needs the config file and the host, so the controller owns it and the
    // view just asks.
    let onConfigureExtension: (ExtensionRow) -> Void
    // Leaving one of the Settings sub-pages. Owned by the controller for the
    // same reason: both exits leave Settings a note about which row to resume
    // the keyboard on, and the chevron here and ← in the key handler have to
    // do the identical thing.
    let onCloseExtensionsBrowser: () -> Void
    // The Other catalogues page, and leaving it, for the same reason.
    @ObservedObject var extensionSources: ExtensionSources
    let onCloseExtensionSources: () -> Void

    // The disk-backed name store. Observed here (rather than inside EventRow)
    // so resolving a nudge's session label stays a render-time lookup that
    // reacts to a rename, while each row's inputs stay down to the resolved
    // string — handing every row the whole session array would rebuild all of
    // them on every 3s poll.
    @EnvironmentObject private var persistence: SessionPersistence

    // Owned here rather than inside historyPane so the key handler's gate
    // (nav.historySearchFocused) and the actual first responder can't drift.
    @FocusState private var historyFieldFocused: Bool

    // Measured, not guessed: whether the tab strip has more tabs than fit is a
    // function of the installed extensions, their label lengths and the panel's
    // width, and the strip only fades its edges when there is something past
    // them. See scrollingTabs.
    @State private var tabsContentWidth: CGFloat = 0
    @State private var tabsViewportWidth: CGFloat = 0

    let onGrantPermissions: () -> Void
    let onOpenFeedEvent: (NudgeEvent) -> Void
    // False only for ScreenshotRenderer, passed on to Settings: see SettingsView.
    var runsOnAppear = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if nav.compactMode, !nav.compactExpanded,
               nav.mode != .bootstrap, nav.mode != .postUpdate {
                // Glance-only widget. Expand button → transient full panel;
                // double-click on the pill → exit compact mode entirely.
                // Callbacks are wired from PanelController so the window
                // resize happens synchronously before SwiftUI re-renders
                // the full panel content into the still-compact frame.
                CompactView(
                    store: store,
                    sessions: sessions,
                    nav: nav,
                    // Both the expand button and double-click exit compact
                    // mode persistently — that's what the user wants: a
                    // one-way "ok I want the full panel from now on."
                    onExpand: { nav.actions?.exitCompactMode() },
                    onExitCompact: { nav.actions?.exitCompactMode() }
                )
            } else if nav.mode == .bootstrap {
                // Full-screen first-launch experience: install + onboarding
                // + Grant Permissions, all in one cohesive flow.
                BootstrapView(
                    nav: nav,
                    hotkeyDisplay: nav.hotkeyDisplay,
                    onInstall: { nav.actions?.runBootstrap() },
                    onGrantPermissions: onGrantPermissions,
                    onQuit: { Bootstrap.userQuit() }
                )
            } else if nav.mode == .postUpdate {
                // Full-screen takeover, no tab strip — matches welcome's
                // single-purpose first-launch feel.
                PostUpdateView(nav: nav, onDismiss: { nav.dismissPostUpdate() })
            } else if nav.mode == .permissions, nav.permissionsReturnMode == .bootstrap {
                // Opened from setup, which has no tab strip: without one here
                // too, the only way on is back to setup.
                permissionsPage
            } else {
                tabStrip
                Divider().opacity(0.4)

                switch nav.mode {
                case .events:   eventsBody
                case .sessions: SessionsView(store: sessions, events: store, nav: nav)
                case .usage:    UsageView(nav: nav)
                case .outcomes: OutcomesTabView(nav: nav)
                case .prs:      PullRequestsView(nav: nav)
                // .id(id) or the two extension tabs share one view identity: a
                // ViewBuilder switch case is a single branch, and the associated
                // value isn't part of identity, so switching between them reused
                // the view and never fired onAppear — leaving the second tab
                // permanently unfetched.
                case .extensionTab(let id):
                    ExtensionTabView(host: extensions, id: id).id(id)
                case .settings:
                    // Fetches the catalogue if it hasn't been, so the
                    // Extensions row can say an update is waiting without
                    // somebody opening the browser to find out. loadIfNeeded
                    // is a no-op once it has loaded.
                    SettingsView(nav: nav, runsOnAppear: runsOnAppear)
                        .onAppear { if runsOnAppear { extensionCatalog.loadIfNeeded() } }
                case .phrases:  PhrasesView(model: phrases) { nav.mode = .settings }
                case .permissions: permissionsPage
                case .extensions:
                    ExtensionsView(catalog: extensionCatalog,
                                   host: extensions,
                                   onConfigure: onConfigureExtension,
                                   onBack: onCloseExtensionsBrowser)
                case .extensionSources:
                    ExtensionSourcesView(model: extensionSources, catalog: extensionCatalog,
                                         installed: nav.installedExtensions,
                                         onBack: onCloseExtensionSources)
                case .updateConfirm:
                    UpdateConfirmView(
                        nav: nav,
                        onCancel: { nav.mode = .settings },
                        onConfirm: { nav.actions?.runUpdate() }
                    )
                case .updating: UpdatingView(nav: nav)
                case .postUpdate: EmptyView()  // handled above
                case .bootstrap:  EmptyView()  // handled above
                case .uninstall:
                    UninstallView(
                        nav: nav,
                        onCancel: { nav.mode = .settings },
                        onConfirm: { nav.actions?.runUninstall() }
                    )
                }
            }
        }
        .environment(\.editingText, nav.editingText)
        .environment(\.escapeCancels, nav.escapeCancels)
    }

    private var permissionsPage: some View {
        PermissionsView(model: permissions,
                        backLabel: nav.permissionsReturnMode == .bootstrap ? "Setup" : "Settings",
                        onBack: { nav.mode = nav.permissionsReturnMode })
    }

    // The badge on the Tickets tab. Counts exactly the groups that tab renders,
    // via nav's memoized rollup. Re-reading the ledger here meant sorting every
    // record and building a set on each render of *any* tab (this sits above the
    // mode switch), and it keyed by `ticket ?? branch` while the tab groups by
    // `ticket ?? repoRoot`, so the badge over-counted. Reads nav.handoffsRevision
    // so the count refreshes when a Stop adds a session while the panel is open.
    private var ticketGroupCount: Int {
        _ = nav.handoffsRevision
        return nav.visibleOutcomeGroups().count
    }

    private func tabLabel(_ mode: PanelMode) -> String {
        switch mode {
        case .events:   return "Events"
        case .sessions: return "Sessions"
        case .usage:    return "Usage"
        case .outcomes: return "Outcomes"
        case .prs:      return "PRs"
        case .settings: return "Settings"
        case .extensionTab(let id): return nav.extensionTab(id: id)?.label ?? id
        // Listed, not defaulted: a new tab should fail to compile here rather
        // than render an unlabelled one.
        case .phrases, .permissions, .extensions, .extensionSources, .updateConfirm, .updating,
             .postUpdate, .bootstrap, .uninstall:
            return ""
        }
    }

    private func tabCount(_ mode: PanelMode) -> Int {
        switch mode {
        case .events:   return store.pendingCount
        case .sessions: return sessions.liveSessions.count
        case .outcomes: return ticketGroupCount
        case .prs:      return nav.pullRequestRows.count
        default:        return 0
        }
    }

    private func tabDot(_ mode: PanelMode) -> Color? {
        guard mode == .settings else { return nil }
        if !nav.missingPermissions.isEmpty { return .orange }
        return nav.updateAvailable != nil || !nav.extensionsWithUpdates.isEmpty ? .accentColor : nil
    }

    private var tabStrip: some View {
        HStack(spacing: 4) {
            Image(nsImage: MenuBarController.brandMarkImage(height: 14))
                .padding(.trailing, 4)

            scrollingTabs

            // Pinned outside the scroller, and sized before it: an extension
            // brings its own tab, so the strip is the one row in the panel whose
            // width is set by something the user installs. Inside the scroller
            // they would scroll away with the tabs, and the mute state is not
            // something to have to go looking for.
            muteBell
                .layoutPriority(1)

            // One combined hint instead of per-tab keycaps, which keeps the
            // strip uncluttered while still surfacing the shortcut range.
            HStack(spacing: 2) {
                KeyCapView(symbol: "⌘")
                KeyCapView(symbol: "1-\(min(nav.orderedTabs.count, PanelNav.maxNumberedTabs))")
            }
            .opacity(0.7)
            .layoutPriority(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(WindowDragArea())
    }

    // The tabs themselves, which scroll sideways once they stop fitting.
    //
    // They used to be bare in the strip's HStack, which has no way to say "too
    // many": at the panel's 560pt minimum width the labels wrapped mid-word
    // ("Ses-sions", "Out-come s") and the tabs past the trailing edge were
    // unreachable by mouse. ⌘←→ still stepped onto them, which meant selecting
    // a tab nobody could see.
    private var scrollingTabs: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 4) {
                    // Driven off orderedTabs rather than listed here, so the
                    // strip and the shortcuts can't disagree about what sits
                    // where.
                    ForEach(nav.orderedTabs, id: \.self) { mode in
                        tab(mode, label: tabLabel(mode), count: tabCount(mode),
                            dotColor: tabDot(mode))
                            .id(mode)
                    }
                }
                // The selected tab's fill runs to the edge of its own bounds, so
                // without this the first and last lose a pixel of it to the clip.
                .padding(.horizontal, 1)
                .background(widthReader(TabsContentWidth.self))
                // On the content, not the ScrollView: the helper walks
                // superviews for the NSScrollView, as ThinScrollers does.
                .background(NoHorizontalScroller())
            }
            .scrollIndicators(.hidden)
            .background(widthReader(TabsViewportWidth.self))
            .onPreferenceChange(TabsContentWidth.self) { tabsContentWidth = $0 }
            .onPreferenceChange(TabsViewportWidth.self) { tabsViewportWidth = $0 }
            .mask(tabsMask)
            // ⌘1-9 and ⌘←→ move the selection without touching the scroll
            // offset, so a tab picked by keyboard could sit off the edge; the
            // same reason the Settings sidebar scrolls to its category.
            .onChange(of: nav.mode) { mode in
                guard let anchor = Self.tabStripAnchor(for: mode, in: nav.orderedTabs) else { return }
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(anchor, anchor: nil) }
            }
            .onAppear {
                guard let anchor = Self.tabStripAnchor(for: nav.mode, in: nav.orderedTabs) else { return }
                proxy.scrollTo(anchor, anchor: nil)
            }
        }
        // Greedy in its own axis, so without this it takes the width the bell
        // and the keycaps need. They carry the layout priority; this yields it.
        .layoutPriority(-1)
    }

    private var tabsOverflow: Bool { tabsContentWidth > tabsViewportWidth + 1 }

    // Narrower than the narrowest tab, so a tab is never hidden by the thing
    // whose job is to say a tab is hidden.
    private static let tabFadeWidth: CGFloat = 12

    // The affordance, and the only one there is: a strip that simply clipped
    // gave no sign that a tab was past the edge, which is the state the panel is
    // in on any machine with a few extensions on it.
    //
    // Both edges, because macOS 13 gives no scroll offset to read and guessing
    // which side the hidden tabs are on would be wrong half the time. Fixed
    // width rather than a fraction of the strip: a proportional fade grows with
    // the panel, and at full width it would reach across a whole tab.
    //
    // Collapses to nothing when everything fits, so a panel showing all its tabs
    // has no fade eating the first one's leading edge.
    private var tabsMask: some View {
        HStack(spacing: 0) {
            fadeEdge(leading: true)
            Rectangle().fill(.black)
            fadeEdge(leading: false)
        }
    }

    private func fadeEdge(leading: Bool) -> some View {
        LinearGradient(colors: leading ? [.clear, .black] : [.black, .clear],
                       startPoint: .leading, endPoint: .trailing)
            .frame(width: tabsOverflow ? Self.tabFadeWidth : 0)
    }

    private func widthReader<Key: PreferenceKey>(_ key: Key.Type) -> some View
    where Key.Value == CGFloat {
        GeometryReader { geometry in
            Color.clear.preference(key: key, value: geometry.size.width)
        }
    }

    // Which tab the strip should keep in view for a mode. Settings' own
    // sub-pages are not tabs, so scrolling to the mode itself targets an id the
    // strip never renders and silently does nothing; the tab they belong to is
    // what should stay visible while you are inside one.
    static func tabStripAnchor(for mode: PanelMode, in tabs: [PanelMode]) -> PanelMode? {
        if tabs.contains(mode) { return mode }
        switch mode {
        case .phrases, .permissions, .extensions, .extensionSources, .updateConfirm, .uninstall:
            return tabs.contains(.settings) ? .settings : nil
        // No strip is drawn in these, so there is nothing to bring into view.
        case .updating, .postUpdate, .bootstrap:
            return nil
        default:
            return nil
        }
    }

    // Global-mute toggle in the header. A click mutes for the configured
    // default duration (or resumes if already muted); the menu bar offers
    // explicit durations. Reading nav.muteTick establishes the dependency so
    // the countdown re-renders off the controller's 30s timer.
    private var muteBell: some View {
        _ = nav.muteTick
        let muted = nav.isMuted
        return Button {
            if muted { nav.actions?.resumeNotifications() }
            else { nav.actions?.muteFor(nav.muteDurationMinutes) }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: muted ? "bell.slash.fill" : "bell")
                    .font(.caption)
                if muted, let until = nav.muteUntil {
                    Text(PanelNav.muteRemainingLabel(until: until))
                        .font(.caption2.monospacedDigit())
                }
            }
            .foregroundStyle(muted ? Color.accentColor : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(muted ? "Muted — click to resume notifications"
                    : "Mute notifications for \(nav.muteDurationMinutes) min")
    }

    private func tab(_ mode: PanelMode, label: String, count: Int, dotColor: Color? = nil) -> some View {
        let isActive = nav.mode == mode
        return Button {
            nav.mode = mode
        } label: {
            HStack(spacing: 5) {
                Text(label)
                    .font(.caption.weight(isActive ? .semibold : .regular))
                    // A tab keeps its natural width and scrolls out of view
                    // instead of being squeezed. Squeezed is what it did: at the
                    // panel's 560pt minimum the labels broke mid-word into
                    // "Ses-sions" and "Out-come s".
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.monospacedDigit())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            Capsule().fill(Color.primary.opacity(isActive ? 0.18 : 0.10))
                        )
                }
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .foregroundStyle(isActive ? Color.primary : Color.secondary)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.25) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    private var eventsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let error = nav.listenerError {
                listenerErrorBanner(error)
            }
            switch nav.eventsPane {
            case .live:
                if store.events.isEmpty {
                    emptyState
                } else {
                    FeedTagChips(store: store, focused: chipFocus)
                    if store.visibleEvents.isEmpty { filteredEmptyState } else { eventList }
                }
            case .history:
                historyPane
            }
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // The pane deliberately opens with the field *unfocused*. A focused
        // field editor consumes keys before NSWindow.keyDown sees them, so
        // grabbing it on entry left ↑↓ / ⌘↑↓ moving the caret rather than the
        // row selection. Typing (or /) hands the keyboard over — see
        // PanelController's history branch — and leaving takes it back.
        .onChange(of: nav.eventsPane) { pane in
            if pane != .history { historyFieldFocused = false }
            // A stale selection from a previous visit would scroll the pane to a
            // row the user didn't ask for, so each visit starts at the top.
            if pane == .history { nav.historySelectedID = nav.filteredHistory.first?.id }
        }
        .onChange(of: nav.historyFilterFocusRequests) { _ in
            historyFieldFocused = true
        }
        // Keyed off focus actually becoming true rather than a scheduled hop —
        // see FieldEditor.collapseSelectionToEnd for why a miss here doesn't
        // fail safe. It also makes / on an existing filter extend it rather
        // than replace it.
        .onChange(of: historyFieldFocused) { focused in
            if focused { FieldEditor.collapseSelectionToEnd() }
        }
    }

    // Durable log, newest first. These records have no FIFO and no PID, so
    // there is nothing here to approve — which is exactly why they live behind
    // the live queue rather than inside it. ⏎ can still bring a row's session
    // forward, found among the running sessions by its id (EventRecord.liveSession).
    private var historyPane: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                TextField("Filter history", text: $nav.historyQuery)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($historyFieldFocused)
                    // Releases the field without clearing it, so you can type a
                    // filter and then walk the results with ↑↓ / ⌘↑↓ — which the
                    // field would otherwise swallow as caret moves.
                    .onSubmit { historyFieldFocused = false }
                if !nav.historyQuery.isEmpty {
                    Button {
                        nav.historyQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            Divider().opacity(0.4)

            if filteredHistory.isEmpty {
                historyEmptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(filteredHistory) { entry in
                                HistoryRow(record: entry.record,
                                           selected: nav.historySelectedID == entry.id)
                                    .id(entry.id)
                                    .contentShape(Rectangle())
                                    .onTapGesture { nav.historySelectedID = entry.id }
                            }
                        }
                        .padding(.top, 4)
                        .padding(.bottom, 8)
                        .background(ThinScrollers())
                    }
                    .frame(maxHeight: .infinity)
                    // Same as the live queue: arrow-key selection moves the model
                    // but not the viewport, so mirror it back into view.
                    .onChange(of: nav.historySelectedID) { newID in
                        guard let newID else { return }
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }
        }
    }

    private var filteredHistory: [HistoryEntry] { nav.filteredHistory }

    private var historyEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: nav.historyQuery.isEmpty ? "clock" : "magnifyingglass")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(nav.historyQuery.isEmpty
                 ? (nav.eventHistoryEnabled ? "No history yet" : "Event history is off")
                 : "Nothing matches \"\(nav.historyQuery)\"")
                .foregroundStyle(.secondary)
                .font(.subheadline)
            if nav.historyQuery.isEmpty, !nav.eventHistoryEnabled {
                Text("Turn it on in Settings → Event history")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 24)
    }

    private func listenerErrorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(error)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.clearedFeed {
            EventsNoticeView(symbol: "checkmark.circle", title: "All caught up")
        } else {
            EventsNoticeView(symbol: "bell.slash", title: "No nudges yet")
        }
    }

    private var filteredEmptyState: some View {
        let none = store.tagFilter.noneShown(among: store.presentTags)
        return EventsNoticeView(symbol: "line.3.horizontal.decrease.circle",
                                title: none ? "No filters selected" : "Nothing matches the filters",
                                detail: "Click All, or press F to cycle")
    }

    private var eventList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(store.visibleEvents) { event in
                        eventRow(event).id(event.id)
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 8)
                .background(ThinScrollers())
            }
            // Without an explicit max-height claim the ScrollView expands to
            // fit its content, which pushes the last row past the panel's
            // visible bottom — same shape as the prior Usage fix.
            .frame(maxHeight: .infinity)
            // Arrow-key selection changes the model but not the viewport,
            // so the new selection can land off-screen. Mirror it back into
            // view; .center keeps the row comfortably inside the strip
            // rather than flush against the edge.
            .onChange(of: store.selectedID) { newID in
                guard let newID else { return }
                withAnimation(.easeOut(duration: 0.15)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private func eventRow(_ event: NudgeEvent) -> some View {
        EventRow(event: event,
                 selected: store.selectedID == event.id,
                 sessionLabel: event.feedSession.map { SessionDelivery.rowLabel($0, in: sessions.sessions) }
                     ?? SessionLabel.displayName(
                     for: event,
                     in: sessions.sessions,
                     persistence: persistence,
                     allowTabTitle: nav.tabTitleNames
                 ),
                 expanded: store.expandedIDs.contains(event.id),
                 onToggleExpand: { store.toggleExpanded(id: event.id) })
            .contentShape(Rectangle())
            .onTapGesture { store.selectedID = event.id }
            .contextMenu { if event.isReadable { rowMenu(event) } }
    }

    @ViewBuilder
    private func rowMenu(_ event: NudgeEvent) -> some View {
        if event.isFeed {
            Button("Open") { onOpenFeedEvent(event) }
                .disabled(event.url == nil)
        }
        Button(event.isRead ? "Mark as unread" : "Mark as read") {
            store.toggleRead(id: event.id)
        }
        Button("Remove") { store.remove(id: event.id) }
        if let url = event.url {
            Divider()
            Button("Copy link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
    }

    // The chip the keyboard is on, nil when the list has it or there is no row.
    private var chipFocus: FeedChip? {
        nav.chipsFocused && !store.presentTags.isEmpty
            ? FeedChip.focusTarget(last: nav.chipCursor, among: store.presentTags) : nil
    }

    private var footer: some View {
        let hints = Self.eventsFooterHints(
            pane: nav.eventsPane,
            filterFocused: historyFieldFocused,
            liveQueueEmpty: store.events.isEmpty,
            primaryAction: primaryActionLabel,
            dismissLabel: dismissLabel,
            snoozeEnabled: snoozeEnabled,
            muted: nav.isMuted,
            historyCanFocus: nav.selectedHistoryRecord?.liveSession(in: sessions.sessions) != nil,
            feed: FeedFooterState(unread: store.unreadCount,
                                  feedCount: store.events.filter(\.isFeed).count,
                                  readableCount: store.events.filter(\.isReadable).count,
                                  selectedIsReadable: store.selectedEvent?.isReadable == true,
                                  selectedIsRead: store.selectedEvent?.isRead == true,
                                  selectedExpandable: store.selectedEvent?.members.isEmpty == false,
                                  selectedExpanded: store.selectedID.map(store.expandedIDs.contains) == true,
                                  confirmingClear: nav.confirmingClear,
                                  chipsFocused: chipFocus != nil,
                                  hasChips: !store.presentTags.isEmpty)
        )
        return PageFooter {
            ForEach(hints.indices, id: \.self) { FooterHintRow(spec: hints[$0]) }
        }
    }

    // The Events bar, as data. It carries more hints than any other page, so it
    // is the one bar that has to earn its width: ⌘↑↓ rides along on the Select
    // hint instead of paying for a "Top/Bottom" label of its own, which brings
    // the worst case (a Stop row selected while muted) to 590pt and fits the
    // 600pt default with every shortcut still advertised. Below that only Snooze
    // is sheddable, and ShedToFitLayout gives it up rather than run the primary
    // action off the leading edge. Order here is left-to-right.
    static func eventsFooterHints(pane: EventsPane,
                                  filterFocused: Bool,
                                  liveQueueEmpty: Bool,
                                  primaryAction: String?,
                                  dismissLabel: String,
                                  snoozeEnabled: Bool,
                                  muted: Bool,
                                  historyCanFocus: Bool = false,
                                  feed: FeedFooterState = FeedFooterState()) -> [FooterHintSpec] {
        // "Mute" toggles to "Resume" while a timed mute is active — mirrors the
        // header bell and the menu-bar "Resume notifications" item.
        let muteLabel = muted ? "Resume" : "Mute"

        switch pane {
        case .history:
            // ← steps back to the live queue; Esc hides, from here as from
            // everywhere, and PageFooter adds that hint itself.
            //
            // Focused, the field editor owns the keyboard and ↑↓ are caret
            // moves, so ⏎ hands it back to the rows without clearing what's been
            // typed. Unfocused, which is how the pane opens, the rows have the
            // keyboard and / claims the field. ⏎ on a row is offered only while
            // that row's session is still running, since that is all it can reach.
            guard !filterFocused else {
                return [FooterHintSpec(label: "Rows", keys: ["⏎"])]
            }
            let rowHints = [
                FooterHintSpec(label: "Select", keys: ["↑↓", "⌘↑↓"]),
                FooterHintSpec(label: "Filter", keys: ["/"]),
                FooterHintSpec(label: "Back",   keys: ["←"]),
            ]
            guard historyCanFocus else { return rowHints }
            return [FooterHintSpec(label: "Focus", keys: ["⏎"], primary: true)] + rowHints

        case .live where feed.confirmingClear:
            return [
                FooterHintSpec(label: "Clear \(feed.feedCount) feed events", keys: ["C"], primary: true),
            ]

        case .live where feed.chipsFocused:
            return [
                FooterHintSpec(label: "Move",   keys: ["←→"]),
                FooterHintSpec(label: "Toggle", keys: ["⏎"]),
                FooterHintSpec(label: "Only",   keys: ["⇧⏎"]),
                FooterHintSpec(label: "List",   keys: ["F"]),
            ]

        case .live where liveQueueEmpty:
            // Mute is still useful with an empty list — it pre-silences incoming
            // nudges (e.g. heading into a meeting), so keep the shortcut
            // discoverable even here.
            return [
                FooterHintSpec(label: muteLabel,  keys: ["M"]),
                FooterHintSpec(label: "History",  keys: ["H"]),
            ]

        case .live:
            var hints: [FooterHintSpec] = []
            if let primaryAction {
                hints.append(FooterHintSpec(label: primaryAction, keys: ["⏎"], primary: true))
            }
            // ↑↓ pairs into one keycap (as Outcomes and Insights already do),
            // and ⌘↑↓ joins it rather than carrying a "Top/Bottom" label of its
            // own — "Select" covers both, and the label alone cost more width
            // than this bar had to give. Other pages keep the separate hint;
            // they have the room.
            hints.append(FooterHintSpec(label: "Select", keys: ["↑↓", "⌘↑↓"]))
            // Snooze is always rendered so the footer never reflows when
            // selection moves between event types — dimmed when the row isn't
            // snoozable. The S key is wired to fire only for snoozable rows, so
            // the dim state matches behavior. The one sheddable hint here, since
            // it's the only one that applies to a subset of rows.
            hints.append(FooterHintSpec(label: "Snooze", keys: ["S"],
                                        dimmed: !snoozeEnabled, shedOrder: 0))
            hints.append(FooterHintSpec(label: dismissLabel, keys: ["⌫"]))
            hints.append(FooterHintSpec(label: muteLabel, keys: ["M"]))
            hints.append(FooterHintSpec(label: "History", keys: ["H"]))
            // Read shortcuts need a readable event, Clear a feed event, and
            // they shed before anything the bar already advertised. Filters
            // also covers agent turns, so it needs only a chip to focus.
            if feed.hasChips {
                hints.append(FooterHintSpec(label: "Filters", keys: ["F"], shedOrder: -4))
            }
            if feed.feedCount > 0, feed.selectedExpandable {
                hints.append(FooterHintSpec(label: feed.selectedExpanded ? "Collapse" : "Expand",
                                            keys: ["Space"], shedOrder: -5))
            }
            if feed.readableCount > 0 {
                if feed.selectedIsReadable {
                    hints.append(FooterHintSpec(label: feed.selectedIsRead ? "Unread" : "Read",
                                                keys: ["U"], shedOrder: -3))
                }
                hints.append(FooterHintSpec(label: "All read", keys: ["A"],
                                            dimmed: feed.unread == 0, shedOrder: -2))
            }
            if feed.feedCount > 0 {
                hints.append(FooterHintSpec(label: "Clear", keys: ["C"], shedOrder: -1))
            }
            return hints
        }
    }

    private var snoozeEnabled: Bool {
        guard let selected = store.selectedEvent else { return false }
        return selected.kind == .permission && selected.hasActionButton
            && selected.isStillBlocking
    }

    private var primaryActionLabel: String? {
        guard let event = store.selectedEvent else { return nil }
        if event.isFeed { return event.feedAction?.label ?? (event.url == nil ? "Done" : "Open") }
        return event.kind == .permission ? "Approve" : "Open editor"
    }

    // ⌫ denies a blocking permission (writes "deny" to its FIFO); for any other
    // event it's a plain dismiss. Label it to match so the gesture isn't a surprise.
    private var dismissLabel: String {
        guard let event = store.selectedEvent,
              event.kind == .permission, event.hasActionButton,
              // A dead hook can't read a decision, so offering one would be a
              // button that silently does nothing: writeFIFO gets ENXIO and
              // returns. Now that the two are distinguishable, say so.
              event.isStillBlocking else { return "Dismiss" }
        return "Deny"
    }
}


// One line of durable history. Flatter than EventRow on purpose — there is no
// selection, no action, and no snooze state to render, so the row is a plain
// read rather than a control.
private struct HistoryRow: View {

    let record: EventRecord
    let selected: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: record.source.flatMap(EventSource.init(rawValue:)).map(FeedStyle.sourceSymbol)
                  ?? (record.kind == "permission" ? "hand.raised.fill"
                      : record.question == true ? "questionmark.bubble" : "checkmark.circle"))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(record.message)
                    .font(.callout)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    if let project = record.projectName {
                        Text(project)
                        Text("·").foregroundStyle(.quaternary)
                    }
                    Text(record.agent)
                    Text("·").foregroundStyle(.quaternary)
                    Text(RelativeTime.string(record.at))
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22) : Color.clear)
                .padding(.horizontal, 6)
        )
    }
}

// What the footer needs to know about the feed, as data so the hint table
// stays pure.
struct FeedFooterState: Equatable {
    var unread = 0
    var feedCount = 0
    var readableCount = 0
    var selectedIsReadable = false
    var selectedIsRead = false
    var selectedExpandable = false
    var selectedExpanded = false
    var confirmingClear = false
    var chipsFocused = false
    var hasChips = false
}

struct EventRow: View {

    let event: NudgeEvent
    let selected: Bool
    // Resolved by the parent (see PanelContentView.persistence) so a rename
    // still re-renders the row without every row observing the whole session
    // list. nil when we know neither a name nor a project for this event.
    let sessionLabel: String?
    var expanded = false
    var onToggleExpand: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: glyph)
                .font(.body)
                .foregroundStyle(glyphColor)
                .frame(width: 20, alignment: .center)

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(event.title)
                        .font(.subheadline.weight(event.isUnread ? .bold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let term = terminalLabel {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(term)
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    if let label = sessionLabel {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let tab = secondaryTabLabel {
                        Text("·")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                        Text(tab)
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    if event.isFeed, !isSnoozed {
                        EventTimeLabel(date: event.timestamp)
                    } else {
                        Text(rightTimestamp)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    if !event.members.isEmpty {
                        Button { onToggleExpand?() } label: {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 14, height: 14)
                        }
                        .buttonStyle(.plain)
                        .help(expanded ? "Collapse" : "Show each comment")
                    }
                }
                Text(event.message)
                    .font(.callout)
                    .foregroundStyle(event.isUnread ? .primary : .secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
                if expanded {
                    ForEach(Array(event.members.enumerated()), id: \.offset) { _, member in
                        memberLine(member)
                    }
                }
            }
        }
        .opacity(isSnoozed ? 0.55 : 1.0)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowBackground)
        .padding(.horizontal, 6)
    }

    private func memberLine(_ member: FeedMember) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(member.message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(EventTime.listTime(member.at, now: Date()))
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .help(EventTime.fullDate(member.at))
        }
        .padding(.leading, 8)
        .padding(.vertical, 2)
        .overlay(alignment: .leading) {
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 2)
        }
        .contentShape(Rectangle())
        .onTapGesture { if let url = member.url { NSWorkspace.shared.open(url) } }
        .help(member.url == nil ? "" : "Open this comment")
    }

    // Composes the selection tint with a 3pt left-edge accent in the
    // session's stable color — same treatment as the Sessions tab card,
    // so the eye can connect a nudge to its session at a glance.
    private var rowBackground: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.22) : Color.clear)
            if let accent = SessionColor.color(
                agent: event.agent,
                projectPath: event.projectPath,
                tabId: tabIdentifier
            ) {
                Rectangle()
                    .fill(accent.opacity(0.85))
                    .frame(width: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var isSnoozed: Bool {
        guard let until = event.snoozedUntil else { return false }
        return until > Date()
    }

    private var tabIdentifier: String? {
        SessionLabel.tabIdentifier(for: event)
    }

    // iTerm2 tab/session label shown next to the session chip, but only
    // when it adds information — suppress it if it'd just echo the
    // session label we already showed.
    //
    // Equality alone isn't enough once "Name from tab titles" is on, because
    // the two sides are different AppleScript properties of the same tab:
    // notify.sh puts `name of s` in the payload (the *composed* title, with the
    // running job appended — "✳ Fixing the parser (claude)") while
    // ITerm2Integration deliberately reads `autoName` ("✳ Fixing the parser"),
    // which is what the session label resolves to. They never compare equal, so
    // the row rendered the same tab twice. The composed form is the plain one
    // plus a suffix, so a prefix test is what actually catches it.
    private var secondaryTabLabel: String? {
        guard let raw = event.itermTabName?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty,
              raw != sessionLabel,
              !echoesSessionLabel(raw)
        else { return nil }
        return raw
    }

    // True when `raw` is the session label plus iTerm2's trailing job suffix.
    // Guards on a non-empty label so a nil/empty one can't make every tab name
    // look like an echo.
    private func echoesSessionLabel(_ raw: String) -> Bool {
        guard let label = sessionLabel?.trimmingCharacters(in: .whitespaces),
              !label.isEmpty
        else { return false }
        return raw.hasPrefix(label)
    }

    // Where the event came from. Normalises the helper-process names
    // we capture in the wire payload to short, human-readable labels —
    // "Code Helper (Renderer)" reads as terminal-developer noise; "Code"
    // reads as "this came from VSCode". Returns nil when we don't know
    // the terminal, so the chip silently vanishes for those events.
    // A feed has no terminal; the chip names where it came from instead
    // ("GitHub · stack-nudge#42").
    private var terminalLabel: String? {
        if event.isFeed { return FeedStyle.chip(for: event) }
        guard let raw = event.terminalApp?.trimmingCharacters(in: .whitespaces),
              !raw.isEmpty else { return nil }
        switch raw {
        case "Code", "Code Helper", "Code Helper (Plugin)", "Code Helper (Renderer)":
            return "VSCode"
        case "Cursor", "Cursor Helper", "Cursor Helper (Plugin)", "Cursor Helper (Renderer)":
            return "Cursor"
        case "Antigravity", "Antigravity Helper", "Antigravity Helper (Plugin)", "Antigravity Helper (Renderer)":
            return "Antigravity"
        case "WarpTerminal":             return "Warp"
        case "iTerm", "iTerm2":          return "iTerm2"
        case "ghostty", "Ghostty":       return "Ghostty"
        case "Terminal":                 return "Terminal"
        case "Zed", "zed":               return "Zed"
        default:                         return raw
        }
    }

    // For snoozed events show "snoozed Xm" in place of the relative
    // timestamp so the user can see how long is left until the re-fire.
    private var rightTimestamp: String {
        if let until = event.snoozedUntil, until > Date() {
            return "snoozed " + RelativeTime.string(until)
        }
        return RelativeTime.string(event.timestamp)
    }

    private var glyph: String {
        if isSnoozed { return "moon.zzz.fill" }
        if event.isFeed { return FeedStyle.symbol(for: event) }
        if event.kind == .permission { return "questionmark.circle.fill" }
        // A finished turn shares its icon and colour with its filter chip.
        return FeedStyle.symbol(tag: EventTagFilter.key(for: event), source: .agent)
    }

    private var glyphColor: Color {
        if isSnoozed { return .gray }
        if event.isFeed { return FeedStyle.color(tag: event.tag, source: event.source) }
        if event.kind == .permission { return .orange }
        return FeedStyle.color(tag: EventTagFilter.key(for: event) ?? EventTagFilter.doneKey, source: .agent)
    }
}

// Owns the panel + hotkey + listener + menu bar.
final class PanelController: NSObject, NSApplicationDelegate, PanelKeyDelegate,
                             UNUserNotificationCenterDelegate {

    private var panel: FloatingPanel!
    // Held so applyCompactLayout can swap its corner radius between the
    // full-panel value and the pill's capsule radius — otherwise the
    // smaller-radius rect corners poke past the SwiftUI capsule curve.
    private weak var contentBlurView: NSVisualEffectView?
    private var hotkey: Hotkey?
    private var speakHotkey: Hotkey?
    private let store = EventStore()
    private let sessions = SessionStore()
    let nav = PanelNav()
    private let phrases = PhrasesViewModel()
    private let permissions = PermissionsModel()
    // Into one extension's own page. The model is built here rather than in the
    // view because it needs the config file and the host, and because its
    // unsaved edits have to survive a re-render.
    //
    // Every installed extension gets a page, including one that declares no
    // config keys: the page is where Remove lives, and a row that opens nothing
    // would make Enter mean something different depending on the extension.
    func configureExtension(_ row: ExtensionRow, from origin: PanelMode = .extensions) {
        showExtensionPage(row.id)
    }

    // Every way to an extension's page lands here: its row in Settings →
    // Extensions, the browser's Settings button and ⌘⏎, and ⏎ on an installed
    // row there. The page lives inside Settings, so from anywhere else Settings
    // is opened on it.
    func showExtensionPage(_ id: String) {
        guard nav.installedExtensions.contains(where: { $0.id == id }) else { return }
        if nav.mode == .settings {
            nav.openExtensionPage(id)
        } else {
            // SettingsView resets its selection as it appears and then consumes
            // this, so the page is what it opens on.
            nav.settingsResumeRow = nav.rows(in: .extensionPage(id)).first
            nav.mode = .settings
        }
    }

    // From a Settings row, which knows only the id.
    func openExtension(_ id: String) { showExtensionPage(id) }

    // The two ways back out, in one place each so ← and the chevron cannot
    // disagree. Both leave Settings a note about where the keyboard was, which
    // it consumes on the way in.
    func closeExtensionsBrowser() {
        // A question asked on a page you've left isn't one you answered.
        extensionCatalog.cancelConfirmation()
        nav.settingsResumeRow = .browseExtensions
        nav.mode = .settings
    }

    func openExtensionSources() {
        extensionSources.load()
        nav.mode = .extensionSources
    }

    func closeExtensionSources() {
        nav.settingsResumeRow = .extensionSources
        nav.mode = .settings
    }

    // The Other catalogues page changed the setting: fetch again, so the
    // browser and the page's own sync times describe the new list, and say
    // how many there are on the Settings row.
    private func extensionSourcesChanged() {
        extensionCatalog.requestReload()
        refreshSourcesValue()
    }

    private func refreshSourcesValue() {
        let value = ExtensionSources.settingsValue(ConfigFile.read()[ExtensionSource.configKey])
        if nav.extensionSourcesValue != value { nav.extensionSourcesValue = value }
    }

    private lazy var extensionSources = ExtensionSources(
        didChange: { [weak self] in self?.extensionSourcesChanged() })

    // Removing goes back to the Extensions list, since the page describes
    // something about to stop existing; the list re-anchors once it has gone.
    private func removeExtension(_ id: String) {
        extensionCatalog.remove(id)
        if nav.mode == .settings, case .extensionPage(id) = nav.settingsCategory { nav.settingsBack() }
    }

    // The page's Update row: the same install the browser's Update button runs.
    // Through the same confirmation the browser uses, since an update can
    // raise the tier: the first press asks (the row says so), the second runs.
    private func updateExtension(_ id: String) {
        guard let entry = extensionCatalog.installEntry(for: id, isInstalled: true) else { return }
        extensionCatalog.requestInstall(entry)
    }

    // The catalogues are otherwise only read when Settings or the browser
    // opens, so an update published since launch went unseen until somebody
    // went looking. Checked hourly in the background instead, the first a
    // minute after launch so it doesn't compete with startup; each lands
    // through didLoadCatalogue like any other load, which is what lights the
    // Settings tab dot and its attention row.
    static let extensionCheckInterval: TimeInterval = 60 * 60

    private func startExtensionUpdateChecks() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            self?.extensionCatalog.refreshQuietly()
        }
        extensionCheckTimer = Timer.scheduledTimer(withTimeInterval: Self.extensionCheckInterval,
                                                   repeats: true) { [weak self] _ in
            self?.extensionCatalog.refreshQuietly()
        }
    }

    // Installed and refused, as the Extensions settings category renders them.
    // Rebuilt from the host on every change it already reports, so the settings
    // list and the tab strip can't disagree about what is installed.
    private func refreshInstalledExtensions() {
        nav.installedExtensions = extensionCatalog.settingsRows(installed: extensions.manifests,
                                                                refused: extensions.refused)
        refreshBrowseValue()
    }

    private func refreshBrowseValue() {
        let value = ExtensionCatalog.browseRowValue(load: extensionCatalog.load,
                                                    catalogue: extensionCatalog.entries,
                                                    installed: nav.installedExtensions)
        if nav.browseExtensionsValue != value { nav.browseExtensionsValue = value }
        refreshSourcesValue()
    }

    private lazy var extensionCatalog: ExtensionCatalog = ExtensionCatalog(
        fetchCatalogue: { ExtensionInstaller.fetchCatalogue() },
        // The tier is recorded only once the install has succeeded, from the
        // index entry it was installed from. Recorded before didChange runs
        // discovery, so a service extension starts with its grant the first
        // time rather than being refused and then restarted.
        performInstall: { entry in
            // Only the source a copy came from can update it. The browser
            // offers nothing else, and this holds whatever asks.
            let isInstalled = ExtensionRuntime.directory(for: entry.id)
                .map { FileManager.default.fileExists(atPath: $0) } ?? false
            let sources = ExtensionTiers.readSources()
            if ExtensionTiers.installedFromElsewhere(entry, isInstalled: isInstalled, sources: sources) {
                return .failure(.installedFromElsewhere(entry.id))
            }
            let result = ExtensionInstaller.install(entry, from: ExtensionInstaller.releaseSources(for: entry))
            if case .success = result { ExtensionTiers.record(entry) }
            return result
        },
        performRemove: { id in
            let result = ExtensionInstaller.remove(id)
            if case .success = result { ExtensionTiers.forget(id) }
            return result
        },
        didChange: { [weak self] in self?.extensions.load() },
        didLoadCatalogue: { [weak self] in
            guard let self else { return }
            // A fresh index re-checks every recorded tier, unless
            // STACKNUDGE_EXTENSIONS_LOCAL_TIERS says the file is the word.
            // Reloading is what restarts a demoted service with its smaller
            // grant (or refuses it outright once it's below the service tier).
            if ExtensionTiers.reconcile(with: self.extensionCatalog.listings,
                                        unavailable: Set(self.extensionCatalog.unavailableSources.keys)) {
                self.extensions.load()
            }
            // A fetched catalogue is what gives an installed row something to
            // compare against, so the Settings list is rebuilt when one lands.
            self.refreshInstalledExtensions()
        },
        adoptSources: { ExtensionTiers.adoptUnrecordedSources(listings: $0) })
    // Extensions publish their tabs through nav, so nav stays the single source
    // of tab order and this stays the single source of what's in them.
    private lazy var extensions = ExtensionHost(onTabsChanged: { [weak self] tabs in
        self?.nav.extensionTabs = tabs
        self?.refreshInstalledExtensions()
        self?.refreshExtensionSettingsPages()
        // The holder is named by its manifest, which may only now be loaded.
        self?.refreshPresenceHolder()
    }, onRefusalsChanged: { [weak self] count in
        self?.nav.refusedExtensionCount = count
        self?.refreshInstalledExtensions()
    }, onGlancesChanged: { [weak self] glances in
        self?.nav.extensionGlances = glances
    }, signals: SignalRegistry(path: SignalRegistry.defaultPath))
    private var listener: EventListener?
    // The local MCP server on ~/.stack-nudge/mcp.sock, and what keeps its
    // clients told about changes (docs/design/local-mcp.md).
    private var mcpServer: MCPServer?
    private var mcpChanges: MCPChangeWatcher?
    private var menuBar: MenuBarController?
    private var companion: CompanionController?
    private var githubFeed: GitHubFeedPoller?
    private var updateChecker: UpdateChecker?
    private var updater: Updater?
    private var extensionCheckTimer: Timer?
    private let claudeCliQuotaProbe = ClaudeCliQuotaProbe()
    // Claude logins other than the default one, by config dir. See
    // refreshOtherClaudeAccounts.
    private var otherClaudeProbes: [String: ClaudeCliQuotaProbe] = [:]
    // The last ClaudeConfigDirs.scan, kept between polls since it only reruns
    // every scanInterval.
    private var claudeConfigDirScan: (at: Date, dirs: [String])?
    private let codexQuotaProbe = CodexQuotaProbe()
    // Codex logins other than the default one, by CODEX_HOME. See
    // refreshOtherCodexLogins.
    private var otherCodexProbes: [String: CodexQuotaProbe] = [:]
    private var codexHomeScan: (at: Date, dirs: [String])?
    // What adoptCodexLogins works from: the homes found, in order, and the
    // latest account and snapshot each one's probe reported. Each is held
    // across a reading that didn't say, as the default login's are.
    private var codexHomes: [String] = []
    private var codexHomeAccounts: [String: CodexAccount] = [:]
    private var codexHomeSnapshots: [String: (snapshot: CodexQuotaSnapshot, at: Date)] = [:]
    // CodexAccount.id of the default login, so an extra home signed in to the
    // same account isn't a second row of the same numbers.
    private var codexDefaultAccount: String?
    // When each extra home's alerts last looked at its numbers, since its probe
    // hands back the same reading until it's due again.
    private var lastCodexAlertAt: [String: Date] = [:]
    private let antigravityUsageProbe = AntigravityUsageProbe()
    // Lazy because it shares the nav's history store rather than opening its
    // own, so pi's transcripts are parsed once for the graph and the budget.
    private lazy var piUsageProbe = PiUsageProbe(store: nav.usageStore)
    private var quotaTimer: Timer?
    private var logRotationTimer: Timer?
    // Last outcome derived per repo+branch, alongside the git values it was
    // derived from, so refreshOutcomes can skip re-deriving what hasn't moved.
    // Main-thread only (see refreshOutcomes for the snapshot/write-back).
    private var outcomeCache: [String: (inputs: OutcomeInputs, status: OutcomeStatus)] = [:]
    // Both Tickets-tab refreshes are requested on every appearance of the tab, so
    // they are gated. Outcomes are local git and cheap once warm; the PR fetch is
    // network against a rate-limited API, hence the wider window.
    private lazy var outcomeGate = RefreshGate(interval: 30) { [weak self] in
        self?.performRefreshOutcomes()
    }
    private lazy var pullRequestGate = RefreshGate(interval: 120) { [weak self] in
        self?.performRefreshPullRequests()
    }
    private struct TranscriptRefreshKey: Equatable {
        let pid: Int
        let agent: String
        let projectPath: String?
        let claudeSessionID: String?
        let liveStatus: String?
        let lastActivityAt: Date?
    }
    // Subscriptions to other ObservableObjects we react to from PanelController.
    // Currently: SessionStore.sessions → refresh transcript stats proactively
    // so threshold alerts fire even when no hook has arrived yet.
    private var cancellables = Set<AnyCancellable>()
    // Tracks whether the banner has already fired this period per tier so
    // we don't refire on every poll. Reset when the tier's resets_at
    // advances (a new period started, fresh budget).
    // Per-tier alert state. `maxBucketFired` is the highest 5%-bucket
    // (80, 85, 90, …) we've already alerted on; further alerts only fire
    // when utilization crosses into a *new* higher bucket. `peakUtil`
    // detects period rollover heuristically — a >30 pp drop from the
    // running peak resets the bucket gate (the 5-hour window's
    // resets_at slides forward every poll so we can't trust it).
    private var quotaLastFired: [String: (maxBucketFired: Int, peakUtil: Double)] = [:]

    // When a notification banner is clicked, macOS fires
    // applicationShouldHandleReopen BEFORE userNotificationCenter(_:didReceive:).
    // Our reopen handler shows the panel; didReceive then hides it as
    // part of the banner-click flow — producing a visible flash. We
    // defer the reopen-show and let didReceive cancel it by setting
    // this deadline. See applicationShouldHandleReopen for the deferral
    // logic and didReceive for the cancellation.
    private var bannerActivationUntil: Date = .distantPast

    // Last time onAppend fired. macOS can deliver applicationShouldHandleReopen
    // as a side effect of posting a banner (notably under Ghostty), not just
    // when the user clicks one — so the bannerActivationUntil veto, which
    // only sets in didReceive, doesn't catch this case. Suppress the deferred
    // showPanel for ~2s after any event arrival so a banner post never
    // pops the panel uninvited.
    private var lastEventArrivalAt: Date = .distantPast

    // UserDefaults keys for panel size + origin persistence. UserDefaults
    // lives in ~/Library/Preferences/com.stackonehq.stack-nudge.plist, so it
    // survives uninstall/reinstall cycles of ~/.stack-nudge/ and across
    // app updates that swap the .app bundle.
    private static let panelSizeKey   = "PanelSize"
    private static let panelOriginKey = "PanelOrigin"
    private static let panelDefaultSize = NSSize(width: 600, height: 320)
    private static let panelMinWidth:  CGFloat = 560
    private static let panelMinHeight: CGFloat = 260

    // The app's half of Away. The presence signal comes from a service
    // extension; what the app does with it is here: publish it on nav, and
    // lock the screen on "away" if Settings → Away says to. A holder that
    // crashes or stops is reset to "present" by the registry, which comes
    // through here too and never locks.
    private func wirePresence() {
        extensions.signals.onChange = { [weak self] signal, value in
            guard let self else { return }
            let reaction = PresenceReaction.on(signal, value: value, lockWhenAway: self.nav.awayLock)
            guard let away = reaction.isAway else { return }
            self.nav.isAway = away
            NSLog("stack-nudge: presence: %@%@", value, reaction.locks ? ", locking the screen" : "")
            if reaction.locks { ScreenLock.lock() }
        }
        extensions.signals.onHoldersChange = { [weak self] in self?.refreshPresenceHolder() }
        refreshPresenceHolder()
    }

    private func refreshPresenceHolder() {
        let id = extensions.signals.holders[.presence]
        nav.presenceHolderID = id
    }

    // Settings pages for the extensions that asked for one, and the saved
    // values of their keys. Only the declared keys are read into nav, for the
    // same reason the config page reads only those.
    private func refreshExtensionSettingsPages() {
        let pages = extensions.manifests.map { manifest in
            ExtensionSettingsPage(id: manifest.id, name: manifest.name, keys: manifest.config,
                                  allowed: extensions.granted(manifest.id).map(\.plainWords),
                                  tab: manifest.hasTab ? tabLabel(forExtension: manifest.id) : nil,
                                  usesActions: extensions.granted(manifest.id).contains { $0 == .sessionFocus || $0 == .panelOpen },
                                  hasGlance: manifest.glance && manifest.hasTab)
        }
        nav.extensionConfigValues = Self.extensionConfigValues(ConfigFile.read(), pages: pages)
        if nav.extensionSettingsPages != pages { nav.extensionSettingsPages = pages }
    }

    // Only the declared keys of installed extensions, and only set ones. The
    // config file holds forty-odd other settings, one of them a Slack token,
    // and none of them belong behind an extension's page.
    static func extensionConfigValues(_ config: [String: String],
                                      pages: [ExtensionSettingsPage]) -> [String: String] {
        let declared = Set(pages.flatMap { $0.keys.map(\.key) })
        return config.filter { declared.contains($0.key) && !$0.value.isEmpty }
    }

    // "Tab ⌘3", or "Tab" past the ninth.
    private func tabLabel(forExtension id: String) -> String {
        guard let index = nav.orderedTabs.firstIndex(of: .extensionTab(id)),
              index < PanelNav.maxNumberedTabs else { return "Tab" }
        return "Tab ⌘\(index + 1)"
    }

    // The status on each Extensions list row. Recomputed when anything it
    // reads changes; cheap, and a list row that lags its page is a bug.
    private func refreshExtensionListStatus() {
        var status: [String: String] = [:]
        for row in nav.installedExtensions {
            let manifest = extensions.manifest(row.id)
            status[row.id] = ExtensionListStatus.text(
                refused: row.refusedReason != nil,
                update: row.updateAvailable ? row.availableVersion : nil,
                isService: manifest?.mode == .service,
                serviceState: manifest?.mode == .service
                    ? ExtensionHost.stateLabel(extensions.services[row.id]) : nil,
                holdsPresence: nav.presenceHolderID == row.id,
                isAway: nav.isAway,
                tab: manifest?.hasTab == true ? tabLabel(forExtension: row.id) : nil)
        }
        if nav.extensionListStatus != status { nav.extensionListStatus = status }
    }

    // What an extension's page needs from the host as it changes: the choices
    // its service offers, a status line from its latest document, and, for a
    // view extension, a fetch when its page is opened (it has no tab whose
    // opening would do that).
    private func wireExtensionSettingsPages() {
        nav.onExtensionConfigChanged = { [weak self] id in self?.extensions.configChanged(id) }
        nav.onUpdateExtension = { [weak self] id in self?.updateExtension(id) }
        nav.onCancelUpdateConfirmation = { [weak self] in self?.extensionCatalog.cancelConfirmation() }
        // A failed or started load changes what the Browse row says too, not
        // only a successful one.
        extensionCatalog.$load
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshBrowseValue() }
            .store(in: &cancellables)
        extensionCatalog.$confirming
            .sink { [weak self] id in self?.nav.extensionConfirming = id }
            .store(in: &cancellables)
        nav.onRemoveExtension = { [weak self] id in self?.removeExtension(id) }
        // The list's status column reads all of these.
        Publishers.Merge4(
            extensions.$services.map { _ in () },
            nav.$installedExtensions.map { _ in () },
            nav.$isAway.map { _ in () },
            nav.$presenceHolderID.map { _ in () })
            .merge(with: nav.$extensionTabs.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshExtensionListStatus()
                // Grants change as services start; the page's Allowed line follows.
                self?.refreshExtensionSettingsPages()
            }
            .store(in: &cancellables)
        extensions.$choices
            .sink { [weak self] choices in self?.nav.extensionChoices = choices }
            .store(in: &cancellables)
        extensions.$panes
            .sink { [weak self] panes in
                guard let self else { return }
                var status: [String: String] = [:]
                for page in self.nav.extensionSettingsPages {
                    status[page.id] = panes[page.id].flatMap(ExtensionHost.statusLine)
                }
                if self.nav.extensionStatus != status { self.nav.extensionStatus = status }
            }
            .store(in: &cancellables)
        nav.$settingsCategory
            .removeDuplicates()
            .sink { [weak self] category in
                if case .extensionPage(let id) = category { self?.extensions.tabAppeared(id) }
                // Counted on the MCP row, so read as the category opens.
                if category == .mcp { self?.nav.refreshMCPClients() }
            }
            .store(in: &cancellables)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Pre-1.7 users had `stack-nudge.app` in ~/Applications/. If we're
        // running from the new `StackNudge.app` location, scrub the
        // stale bundle + rewrite the launchd plist so launchctl points
        // at us, not the old path.
        Bootstrap.migrateBundleNameIfNeeded()
        // Updater preserves the previous bundle at StackNudge.app.old as a
        // rollback safety net. We're the new bundle, we've successfully
        // launched, so the safety net has served its purpose — recycle it
        // so Spotlight stops indexing two StackNudge.app entries.
        Bootstrap.cleanupPostUpdateBackup()
        // We're back up, so any prior user-Quit intent is satisfied. Clear
        // the marker so notify.sh will relaunch us on the next event after
        // the *next* Quit.
        Bootstrap.clearUserQuitMarker()
        // Off main: rotating copies up to the size limit to disk.
        DispatchQueue.global(qos: .utility).async { LogRotation.rotateInstalledLogs() }
        logRotationTimer = Timer.scheduledTimer(withTimeInterval: LogRotation.checkInterval,
                                                repeats: true) { _ in
            DispatchQueue.global(qos: .utility).async { LogRotation.rotateInstalledLogs() }
        }
        // Updates swap the .app but never the installed hook script, so a
        // self-updating machine can run a current panel against a notify.sh from
        // any earlier release, one that omits payload fields we now depend on.
        // Repair it here, while we know the bundle we shipped with. A rewrite
        // resets Codex's hook-trust hash (Codex silently skips a changed hook
        // until re-trusted, and there's no trust API for us to call), so when one
        // happens and Codex is wired, nudge the user to re-trust via /hooks.
        // The same drift, for the hooks themselves: wired agents are brought in
        // line with this version's hook-manifest.json (new events added, dropped ones
        // removed, our commands repointed to the current path and arg). Codex wants a re-trust after either: a changed
        // notify.sh, or a changed entry in its hooks.json.
        let scriptRefreshed = Bootstrap.refreshNotifyScriptIfNeeded() != nil
        let rewired = Bootstrap.reconcileWiredAgents()
        if scriptRefreshed || rewired.contains(.codex),
           FileManager.default.fileExists(atPath: "\(NSHomeDirectory())/.codex/hooks.json") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.postCodexRetrustBanner()
            }
        }

        let size = Self.loadSavedPanelSize()
        let frame = NSRect(origin: .zero, size: size)
        panel = FloatingPanel(contentRect: frame)
        panel.keyDelegate = self

        // HUD-blur background, rounded corners. SwiftUI hosts inside.
        let blur = NSVisualEffectView(frame: frame)
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        blur.wantsLayer = true
        blur.layer?.cornerRadius = 12
        blur.layer?.masksToBounds = true
        contentBlurView = blur

        let host = NSHostingView(rootView: PanelContentView(
            store: store, sessions: sessions, nav: nav, phrases: phrases, permissions: permissions,
            extensions: extensions, extensionCatalog: extensionCatalog,
            onConfigureExtension: { [weak self] row in self?.configureExtension(row) },
            onCloseExtensionsBrowser: { [weak self] in self?.closeExtensionsBrowser() },
            extensionSources: extensionSources,
            onCloseExtensionSources: { [weak self] in self?.closeExtensionSources() },
            onGrantPermissions: { [weak self] in self?.handleGrantPermissions() },
            onOpenFeedEvent: { [weak self] event in self?.openFeedEvent(event) }
        ).environmentObject(SessionPersistence.shared))
        // Don't let SwiftUI's preferred / intrinsic content size drive
        // the NSPanel frame. The panel is user-resizable + size-persisted;
        // a tab whose root view reports a different sizeThatFits (e.g.,
        // the Loading-quota empty state) was causing the window to
        // resize on every switch.
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        blur.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: blur.topAnchor),
            host.bottomAnchor.constraint(equalTo: blur.bottomAnchor),
            host.leadingAnchor.constraint(equalTo: blur.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: blur.trailingAnchor),
        ])
        panel.contentView = blur

        positionPanel()
        observePanelFrameChanges()

        let config = PanelConfig.load()
        nav.hotkeyDisplay = config.hotkeySpec
        _ = registerHotkey(spec: config.hotkeySpec)
        nav.speakHotkeyDisplay = config.speakSelectionHotkeySpec
        _ = registerSpeakHotkey(spec: config.speakSelectionHotkeySpec)

        startListener()
        menuBar = MenuBarController(panelController: self)
        extensionCatalog.didRemove = { [weak self] in self?.nav.forgetMenuBarExtension($0) }
        // Hopped to the next turn because @Published fires before the value is
        // set, and refreshStatusBadge reads nav.
        nav.$extensionGlances.combineLatest(nav.$menuBarExtensions, nav.$extensionSettingsPages)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusBadge() }
            .store(in: &cancellables)
        companion = CompanionController(
            store: store, sessions: sessions, nav: nav,
            onClick: { [weak self] in self?.toggle() },
            onContextMenu: { [weak self] event, view in self?.menuBar?.popUpMenu(for: event, in: view) })
        // A finished turn in a muted session does not nod the companion either.
        companion?.interrupts = { [weak self] event in
            guard let self else { return true }
            return event.bypassMute || !self.nav.isSessionMuted(event: event, in: self.sessions.sessions)
        }
        companion?.onMove = { [weak self] in
            guard let self, self.panel.isVisible, !self.nav.compactMode else { return }
            self.positionPanel()
        }
        // Hopped to the next turn because @Published fires before the value is
        // set, and the redraw reads nav.
        nav.$menuBarIcon
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshStatusBadge() }
            .store(in: &cancellables)
        let feed = GitHubFeedPoller(run: { [weak self] body in Self.githubGraphQL(body, useGH: self?.nav.githubUseGH ?? true) },
                                    deliver: { [weak self] events in events.forEach { self?.store.append($0) } },
                                    snapshot: { [weak self] snapshot, login in
                                        self?.nav.pullRequestSnapshot = snapshot
                                        self?.nav.pullRequestLogin = login
                                        if self?.nav.githubActivityEnabled == true {
                                            self?.extensions.updateGitHub(on: true, GitHubSnapshot.list(snapshot))
                                        }
                                    })
        githubFeed = feed
        // Before setEnabled, so the first poll already searches the right way.
        // Turning team requests back on fetches them now, not at the next tick.
        nav.$githubTeamReviews
            .removeDuplicates()
            .sink { feed.setTeamReviews($0) }
            .store(in: &cancellables)
        nav.$githubTeamReviews
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in if self?.nav.githubActivityEnabled == true { feed.pollNow() } }
            .store(in: &cancellables)
        nav.$githubActivityEnabled
            .removeDuplicates()
            .sink { feed.setEnabled($0) }
            .store(in: &cancellables)
        // Services granted `event:github` hear the setting as it is, with the
        // PRs already known (none before the first poll).
        nav.$githubActivityEnabled
            .removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                self.extensions.updateGitHub(on: on, on ? self.extensions.githubSnapshots : [])
            }
            .store(in: &cancellables)
        // A fresh sign-in polls at once rather than at the next 3-minute tick.
        nav.$githubSignedIn
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .sink { [weak self] _ in if self?.nav.githubActivityEnabled == true { feed.pollNow() } }
            .store(in: &cancellables)

        nav.actions = SettingsActions(
            checkPermissions: { [weak self] in self?.showPermissions() },
            openConfig: { [weak self] in
                // Same z-order issue: the editor app's regular window opens
                // below our floating panel. Hide the panel first.
                self?.panel.orderOut(nil)
                self?.nav.mode = .events
                NSWorkspace.shared.open(URL(fileURLWithPath: ConfigFile.path))
            },
            editPhrases:      { [weak self] in
                self?.phrases.load()
                self?.phrases.selectedRow = nil
                self?.nav.mode = .phrases
            },
            browseExtensions: { [weak self] in self?.nav.mode = .extensions },
            openExtensionSources: { [weak self] in self?.openExtensionSources() },
            openExtension: { [weak self] id in self?.openExtension(id) },
            openReleaseNotes: {
                // Versioned tag URL when we know the bundle version,
                // otherwise the releases index. Tag URL falls through
                // to /releases on 404, so a typo'd version still lands
                // the user somewhere useful.
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
                let url = version.flatMap {
                    URL(string: "https://github.com/StackOneHQ/stack-nudge/releases/tag/v\($0)")
                } ?? URL(string: "https://github.com/StackOneHQ/stack-nudge/releases")!
                NSWorkspace.shared.open(url)
            },
            checkForUpdates:  { [weak self] in self?.runUserUpdateCheck() },
            beginUpdate:      { [weak self] in self?.beginUpdateFlow() },
            runUpdate:        { [weak self] in self?.updater?.run() },
            beginUninstall:   { [weak self] in self?.beginUninstallFlow() },
            runUninstall:     { [weak self] in self?.runUninstall() },
            runBootstrap:     { [weak self] in self?.runBootstrap() },
            quit:             { Bootstrap.userQuit() },
            expandFromCompact: { [weak self] in self?.expandFromCompact() },
            exitCompactMode:   { [weak self] in self?.exitCompactMode() },
            muteFor:             { [weak self] minutes in self?.muteFor(minutes: minutes) },
            resumeNotifications: { [weak self] in self?.resumeNotifications() },
            resetCompanionPosition: { [weak self] in
                MainActor.assumeIsolated { self?.companion?.resetPosition() }
            },
            applyEventHistorySetting: { [weak self] in self?.applyEventHistorySetting() },
            clearEventHistory:        { [weak self] in self?.clearEventHistory() },
            pasteSlackSetup:  { [weak self] in self?.pasteSlackSetup() },
            detectSlackUser:  { [weak self] in self?.detectSlackUser() },
            sendSlackTest:    { [weak self] in self?.sendSlackTest() }
        )
        nav.setHotkey = { [weak self] spec in
            self?.registerHotkey(spec: spec) ?? false
        }
        nav.setSpeakHotkey = { [weak self] spec in
            self?.registerSpeakHotkey(spec: spec) ?? false
        }
        nav.refreshOutcomes = { [weak self] in self?.refreshOutcomes() }
        nav.refreshPullRequests = { [weak self] in self?.refreshPullRequests() }
        nav.refreshPullRequestsNow = { [weak self] in self?.refreshPullRequestsNow() }
        nav.refreshPiBudget = { [weak self] in self?.refreshPiUsage() }
        nav.startGithubSignIn = { [weak self] in self?.startGithubSignIn() }
        nav.cancelGithubSignIn = { [weak self] in self?.cancelGithubSignIn() }

        startConfigWatcher()
        setupNotificationCenter()
        store.onAppend = { [weak self] event in
            self?.lastEventArrivalAt = Date()
            self?.postBannerIfNeeded(event)
            // Register the watch now rather than waiting up to 5s, so the
            // menu-bar count appears with the banner.
            self?.tickAttention()
            self?.refreshTranscriptStats(for: event)
            self?.captureHandoff(for: event)
            self?.noteHistory(event)
            self?.nav.reactToEvent(event.kind)
            if let (name, data) = MCPAppEvents.occurrence(for: event) {
                self?.mcpServer?.emit(name, data: data, eventID: event.id.uuidString)
            }
            // Only live arrivals reach onAppend, so events restored at launch never nod.
            MainActor.assumeIsolated { self?.companion?.noteArrival(event) }
        }
        nav.loadFromConfig()  // populate panelPinned + other live values up-front
        // Now rather than on the next turn, so the icon never shows in the
        // default colour first.
        refreshStatusBadge()
        // After the config, so the server's first view of the settings is the
        // user's: started earlier, the load reads to its clients as every
        // non-default setting changing at once.
        startMCPServer()
        // Scan agent configs for missing wires (post-update / post-install
        // reconciliation). Surfaces a "Set up X" banner in Settings when
        // any detected agent lacks our notify.sh hook.
        nav.refreshUnwiredAgents()
        // Probe runtime grants so the Settings tab dot + "Permissions needed"
        // banner reflect reality from first launch, not just after the user
        // opens Settings.
        nav.refreshPermissions()
        permissions.onRefresh = { [weak self] in self?.nav.refreshPermissions() }

        updateChecker = UpdateChecker(nav: nav)
        updateChecker?.start()
        nav.onUpdateChannelChanged = { [weak self] in self?.updateChecker?.check() }
        startExtensionUpdateChecks()
        updater = Updater(nav: nav)

        startQuotaPolling()
        startAttentionTicking()
        // Before the first load, which is what starts service extensions and
        // hands out their signals.
        wirePresence()
        wireExtensionSettingsPages()
        // Before the first load too: a service the last launch left running
        // (it crashed, or was force-quit) is stopped before its replacement
        // starts. Blocks for up to a second, and only when there is one.
        for leftover in ServiceLedger.live.reapLeftovers() {
            FileHandle.standardError.write(Data(
                "stack-nudge: extension \"\(leftover.id)\" was still running from the last launch (pid \(leftover.process.pid)), so it was stopped\n".utf8))
        }
        wireExtensionFeed()
        // Discovery is a directory listing and a few small JSON reads, so it
        // runs inline; nothing is spawned until a tab is opened.
        extensions.load()
        startEventHistory()
        startSlack()
        // The pill (CompactView) reads sessions.sessions for the busy/idle
        // headline and mascot state, so polling has to run as soon as the
        // app is up — not gated on the Sessions tab being visible. Sessions
        // view switches to the foreground cadence while it is on screen.
        sessions.startPolling()

        // Refresh transcript stats when meaningful session state changes,
        // not when ps's display-only elapsed string advances on every poll.
        // Hook events still refresh immediately; sidecar activity changes
        // keep proactive context alerts current.
        sessions.$sessions
            .map { sessions in
                sessions.map {
                    TranscriptRefreshKey(
                        pid: $0.pid,
                        agent: $0.agent,
                        projectPath: $0.projectPath,
                        claudeSessionID: $0.claudeSessionID,
                        liveStatus: $0.liveStatus,
                        lastActivityAt: $0.lastActivityAt
                    )
                }
            }
            .removeDuplicates()
            .sink { [weak self] _ in self?.refreshAllClaudeStats() }
            .store(in: &cancellables)

        // Service extensions granted `event:session` hear each session that
        // starts, ends or changes state, a waiting prompt included.
        sessions.$sessions
            .combineLatest(store.$events)
            .map { SessionSnapshot.list(sessions: $0, events: $1) }
            .removeDuplicates()
            .sink { [weak self] in self?.extensions.updateSessions($0) }
            .store(in: &cancellables)

        // Services granted `event:usage` hear each quota window's percent
        // used, and when it crosses the alert threshold.
        Publishers.CombineLatest4(nav.$quota, nav.$codexQuota, nav.$antigravityQuota, nav.$piQuota)
            .combineLatest(nav.$quotaAlertThreshold)
            .map { UsageSnapshot.list(claude: $0.0, codex: $0.1, antigravity: $0.2, pi: $0.3, threshold: $1) }
            .removeDuplicates()
            .sink { [weak self] in self?.extensions.updateUsage($0) }
            .store(in: &cancellables)

        // Re-apply window layout whenever compact-mode state flips. Covers
        // both the persistent toggle (Settings → "Compact widget") and the
        // transient expanded flag (widget click → expand).
        //
        // Deferred a turn: @Published sinks run in willSet, and the Widget
        // toggle sets compactMode and then compactExpanded. Laid out inline,
        // the second sink saw pill mode with the stale expanded flag and
        // shrank the window to a pill around the full panel.
        nav.$compactMode
            .removeDuplicates()
            .dropFirst()  // initial value applied via applyCompactLayout on launch
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyCompactLayout() }
            .store(in: &cancellables)
        nav.$compactExpanded
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.applyCompactLayout() }
            .store(in: &cancellables)
        // Cadence follows these flags wherever they flip, not just at the call
        // sites that remember to say so — Settings → "Pin panel" expands the pill
        // straight from PanelNav, and the hotkey and focus-loss collapses go
        // through neither showPanel nor hidePanel. Deferred a turn so the
        // @Published value has settled before usageSurfaceDidChange reads it back.
        Publishers.Merge(nav.$compactMode.dropFirst(), nav.$compactExpanded.dropFirst())
            .sink { _ in
                DispatchQueue.main.async { [weak self] in self?.usageSurfaceDidChange() }
            }
            .store(in: &cancellables)
        nav.$compactCorner
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.applyCompactLayout() }
            .store(in: &cancellables)
        nav.$compactSnap
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] snap in self?.handleSnapModeChange(snap) }
            .store(in: &cancellables)
        nav.$compactAlpha
            .removeDuplicates()
            .sink { [weak self] _ in self?.applyCompactAlpha() }
            .store(in: &cancellables)
        nav.$compactContent
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.applyCompactLayout() }
            .store(in: &cancellables)
        store.maxEventsPerSession = nav.eventsPerSession
        nav.$eventsPerSession
            .removeDuplicates()
            .sink { [weak self] value in self?.store.maxEventsPerSession = value }
            .store(in: &cancellables)
        applyCompactLayout()

        // If a previous panel instance was pkilled mid-update by install.sh,
        // it left a status file behind. Read it now and surface a brief toast
        // so the user knows the update completed (or failed).
        if let result = Updater.consumePostUpdateStatus() {
            handlePostUpdateStatus(result: result)
        }

        // First-launch detection: if no install artifacts exist on this Mac,
        // route the user through the bootstrap wizard before they can use
        // anything else. handlePostUpdateStatus took priority above so a
        // freshly-installed user upgrading via auto-update doesn't see the
        // wizard again.
        if !Bootstrap.isInstalled(), nav.mode != .postUpdate {
            nav.bootstrapAvailableAgents = Bootstrap.availableAgents()
            // Pre-select every detected agent — Claude, Cursor, Codex,
            // and Gemini all wire real hooks. Earlier versions excluded
            // Gemini because its row was info-only; that's no longer
            // true (AfterAgent + Notification are wired now).
            nav.bootstrapSelectedAgents  = Set(nav.bootstrapAvailableAgents)
            nav.bootstrapPhase           = .idle
            nav.mode                     = .bootstrap
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.panel.makeKeyAndOrderFront(nil)
            }
        }

        // Auto-hide when the panel loses key focus, if pin is off.
        // Detect "click outside" without polling — NSWindow fires this when
        // another window or app takes focus.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panelDidResignKey),
            name: NSWindow.didResignKeyNotification,
            object: panel
        )

        // Footers relabel Esc from "Hide" to "Cancel" while a field has focus.
        firstResponderObservation = panel.observe(\.firstResponder) { [weak self] panel, _ in
            let editing = panel.fieldEditor != nil
            if self?.nav.editingText != editing { self?.nav.editingText = editing }
        }

        // Compact-mode drag handling: explicit mouse-up signal beats the
        // ambiguous time-based debounce. mouseDown resets the "moved"
        // flag; didMoveNotification sets it; mouseUp consults it to
        // decide whether to snap. A plain click without movement doesn't
        // trigger a snap.
        compactMouseEventMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp]
        ) { [weak self] event in
            guard let self,
                  event.window === self.panel,
                  self.nav.compactMode, !self.nav.compactExpanded
            else { return event }
            switch event.type {
            case .leftMouseDown:
                self.compactMovedSinceMouseDown = false
                self.nav.compactDragging = true
            case .leftMouseUp:
                self.nav.compactDragging = false
                if self.compactMovedSinceMouseDown {
                    self.compactMovedSinceMouseDown = false
                    if self.nav.compactSnap {
                        self.snapCompactToNearestCorner()
                    } else {
                        self.persistCompactFreePosition()
                    }
                }
            default: break
            }
            return event
        }
    }

    // Triggered from the welcome screen's "Grant permissions" button. Opens
    // the Permissions page — it shows live status for Notifications,
    // Accessibility, and Automation, with per-row "Prompt" and "Settings"
    // buttons so the user can drive each grant without surprise modal dialogs
    // covering anything.
    private func handleGrantPermissions() {
        showPermissions()
    }

    // Click on the "Update available" row → load release notes (if not
    // already populated by the background checker) and switch to the
    // confirmation mode. The actual install kicks off only when the user
    // hits Update Now / Enter from the confirm view.
    private func beginUpdateFlow() {
        nav.mode = .updateConfirm
        // Fetch release notes lazily if we haven't already.
        if nav.updateReleaseNotes == nil {
            updateChecker?.fetchReleaseNotes { [weak self] body in
                self?.nav.updateReleaseNotes = body
            }
        }
    }

    // Surface the post-update view on first launch after a successful
    // update. Sets the version + mode immediately so the user sees the
    // confirmation right away, then kicks off an async release-notes
    // fetch (gh CLI fallback for private repos) that fills in the body
    // when it arrives. Failures during update get a one-line message
    // logged to stderr — no UI for that case yet.
    private func handlePostUpdateStatus(result: (state: String, version: String, error: String?)) {
        switch result.state {
        case "success":
            // Expand the window BEFORE flipping the mode. The order matters:
            // setting nav.mode = .postUpdate triggers a SwiftUI re-render
            // immediately, and if the window is still pill-sized at that
            // point, PostUpdateView (or even the Events page during a
            // transition) renders into the 320×56 frame and looks crushed.
            // Resizing first guarantees the full-panel content lands in a
            // full-panel-sized window.
            if nav.compactMode, !nav.compactExpanded {
                nav.compactExpanded = true
                // The Combine sinks lay out a turn later, so this call is the
                // only layout before the mode flip below: it commits the
                // synchronous setFrame before SwiftUI work is scheduled.
                applyCompactLayout()
            }
            nav.postUpdateVersion = result.version.isEmpty ? "?" : result.version
            nav.postUpdateNotes = nil
            nav.postUpdateFocus = .gotIt
            nav.mode = .postUpdate
            // Auto-open the panel so the user immediately sees the
            // "what shipped" view rather than discovering it via hotkey.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                NSApp.activate(ignoringOtherApps: true)
                self.panel.makeKeyAndOrderFront(nil)
            }
            if !result.version.isEmpty {
                updateChecker?.fetchReleaseNotes(for: result.version) { [weak self] body in
                    self?.nav.postUpdateNotes = body
                }
            }
        case "failed":
            FileHandle.standardError.write(Data(
                "stack-nudge: previous update failed: \(result.error ?? "unknown")\n".utf8))
        default:
            return
        }
    }

    @objc private func panelDidResignKey(_ notification: Notification) {
        switch Self.resignKeyOutcome(mode: nav.mode, compactMode: nav.compactMode,
                                     pinned: nav.panelPinned, compactExpanded: nav.compactExpanded) {
        case .stay:
            return
        case .collapse:
            // Apply layout synchronously so the panel actually shrinks before
            // SwiftUI re-evaluates body (otherwise the new CompactView renders
            // at the still-large size).
            nav.compactExpanded = false
            applyCompactLayout()
        case .hide:
            guard panel.isVisible else { return }
            hidePanel()
        }
    }

    enum ResignKeyOutcome: Equatable {
        case stay
        case collapse
        case hide
    }

    // What the panel does when something else takes focus.
    static func resignKeyOutcome(mode: PanelMode, compactMode: Bool, pinned: Bool,
                                 compactExpanded: Bool) -> ResignKeyOutcome {
        // Every action on the Permissions page sends focus elsewhere: a grant
        // prompt, System Settings. Hiding or collapsing then would make you
        // summon the panel back after each grant. First, so the widget's
        // collapse below doesn't get there before it.
        if mode == .permissions { return .stay }
        // Compact mode: don't hide on focus loss — the widget is meant to
        // stay visible. Collapse back from "expanded" if the user clicked
        // away while in the full-panel render.
        if compactMode {
            // Pin panel + Widget: Pin wins. Stay full-size on focus loss;
            // the widget collapse still happens via Esc / hotkey / explicit
            // user gestures, but auto-collapse on focus loss is suppressed.
            if pinned { return .stay }
            // The pill never draws the update screen or the first-launch
            // wizard, so collapsing would squeeze them into its frame. They
            // stay up until the user leaves them.
            if mode == .postUpdate || mode == .bootstrap { return .stay }
            return compactExpanded ? .collapse : .stay
        }
        return pinned ? .stay : .hide
    }

    // MARK: - Compact widget layout

    private static let compactWidgetSize = NSSize(width: 290, height: 56)
    private static let compactWidgetUsageSize = NSSize(width: 145, height: 66)
    private static let compactWidgetInset: CGFloat = 14

    private var compactWidgetSizeForMode: NSSize {
        nav.compactContent == .usage
            ? Self.compactWidgetUsageSize
            : Self.compactWidgetSize
    }

    // Apply window size + origin appropriate to the current compact-mode
    // state. Called whenever nav.compactMode or nav.compactExpanded changes
    // and once at launch to handle config-restored state.
    //
    // `snap` overrides nav.compactSnap for callers that run inside its
    // @Published willSet (the $compactSnap sink), where the property still
    // holds the pre-change value. Everyone else passes nil and reads the
    // settled property.
    private func applyCompactLayout(snap: Bool? = nil) {
        if nav.compactMode, !nav.compactExpanded {
            // Widget: shrink + pin to the chosen corner, float above
            // everything, follow the user across spaces. Transparent
            // window background so the SwiftUI Capsule shows through.
            let size = compactWidgetSizeForMode
            // Lower the minimum content size below the widget dimensions
            // so AppKit doesn't enforce the original 560x260 floor after
            // a system event like screen reconfiguration or lock/unlock.
            panel.contentMinSize = size
            var frame = panel.frame
            frame.size = size
            frame.origin = (snap ?? nav.compactSnap)
                ? compactCornerOrigin(for: size)
                : resolvedFreeOrigin(for: size)
            ignoringProgrammaticMove = true
            panel.setFrame(frame, display: true, animate: false)
            ignoringProgrammaticMove = false
            // Match the SwiftUI Capsule's corner radius (half the pill
            // height) so the blur backing doesn't poke out beyond the
            // capsule curve and show as dark squares in the corners.
            contentBlurView?.layer?.cornerRadius = size.height / 2
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary,
                                        .fullScreenAuxiliary, .ignoresCycle]
            panel.hasShadow = false  // SwiftUI Capsule provides its own
            panel.isMovableByWindowBackground = true  // drag to reposition
            // Dropping .resizable kills invisible edge-resize handles and
            // opts out of macOS Sequoia's drag-to-edge tile gesture.
            panel.styleMask.remove(.resizable)
            panel.orderFront(nil)
        } else {
            // Full panel: restore saved size + saved origin. Keep
            // backgroundColor/isOpaque at the original transparent
            // settings — the NSVisualEffectView contentView provides
            // the visual; overriding the window's opacity here would
            // break the blur.
            let size = Self.loadSavedPanelSize()
            var frame = panel.frame
            frame.size = size
            // display:false defers the redraw to AppKit's next layout pass,
            // by which time SwiftUI has re-evaluated body and replaced
            // CompactView with the full panel content. With display:true
            // here, AppKit forces an immediate paint while SwiftUI still
            // has the stale CompactView in its tree — the pill renders into
            // the new larger frame for one frame and the user sees a flicker.
            panel.setFrame(frame, display: false, animate: false)
            // Restore the original layout-protecting minimum so SwiftUI's
            // full panel content (Settings, Sessions, etc.) has room.
            panel.contentMinSize = NSSize(width: 560, height: 260)
            contentBlurView?.layer?.cornerRadius = 12
            panel.level = .floating
            panel.collectionBehavior = []
            panel.hasShadow = true
            panel.isMovableByWindowBackground = false
            panel.styleMask.insert(.resizable)
            positionPanel()
            if nav.compactExpanded {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
        }
        applyCompactAlpha()
    }

    // Called from the widget's expand button. Sets the expanded flag,
    // applies layout synchronously (so the panel is resized before SwiftUI
    // re-renders the full content into the still-compact frame), then
    // brings the window forward.
    // Cadence follows via the $compactExpanded subscription.
    private func expandFromCompact() {
        nav.compactExpanded = true
        applyCompactLayout()
    }

    // Applies the user-configured widget opacity to the window. Only takes
    // effect in pill mode; expanded panel + full-mode are always fully
    // opaque so the user can actually read content.
    private func applyCompactAlpha() {
        if nav.compactMode, !nav.compactExpanded {
            panel.alphaValue = CGFloat(nav.compactAlpha)
        } else {
            panel.alphaValue = 1.0
        }
    }

    // Wraps expandFromCompact for entry points that come from mouse/tap
    // events on the pill itself — the SwiftUI expand button and the
    // double-tap gesture. Notification banners sit at the same screen
    // corner as the pill, so a click meant for the banner can leak
    // through and activate these. Hotkey + keyboard paths (M, global
    // toggle) bypass this veto because keyboard input is unambiguous.
    private func expandFromCompactUserGesture() {
        if Date().timeIntervalSince(lastEventArrivalAt) < 2 { return }
        expandFromCompact()
    }

    // Compact mode is always on, so what used to be "exit compact"
    // (double-click, expand button) now means "expand to full panel
    // temporarily." Calling expandFromCompact lets the existing wiring
    // and Settings actions keep working without renaming.
    private func exitCompactMode() {
        // exitCompactMode is wired into the SwiftUI expand button and the
        // pill's double-tap gesture — both ambiguous in the banner window.
        // The hotkey/M paths call expandFromCompact directly and skip this
        // veto, so a deliberate keystroke still expands instantly.
        expandFromCompactUserGesture()
    }

    // Debounced snap: each move during a drag bumps the deadline forward.
    // After the user releases (no further moves for ~280ms), pick the
    // nearest corner of the active screen, persist it, and animate the
    // panel home.
    // Set TRUE around each programmatic setFrame so the resulting
    // didMoveNotification (which fires synchronously when the frame
    // changes) doesn't get treated as a user drag.
    private var ignoringProgrammaticMove = false
    // Tracks whether the panel actually moved since the user pressed
    // the mouse button. The .leftMouseUp monitor consumes this to
    // decide whether a snap is warranted (a plain click shouldn't snap).
    private var compactMovedSinceMouseDown = false
    private var compactMouseEventMonitor: Any?
    private var firstResponderObservation: NSKeyValueObservation?
    private var globalKeys = GlobalKeyRouter()

    private func snapCompactToNearestCorner() {
        guard nav.compactMode, !nav.compactExpanded else { return }
        let visible = activeScreen().visibleFrame
        let size = panel.frame.size
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        let corner = CompactPlacement.nearestCorner(toCenter: center, in: visible)
        // Animate from the released position to the target corner FIRST.
        // Persist the corner only after the animation finishes — otherwise
        // updating nav.compactCorner mid-animation fires the Combine sink,
        // applyCompactLayout instant-snaps the panel to the new corner,
        // and the subsequent animator setFrame has nothing to tween.
        let target = cornerOrigin(for: size, corner: corner)
        // animator().setFrame updates panel.frame synchronously (the
        // animation is purely visual via Core Animation). Wrap that one
        // synchronous call so its didMove doesn't schedule another snap.
        ignoringProgrammaticMove = true
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(NSRect(origin: target, size: size),
                                      display: true)
        }
        ignoringProgrammaticMove = false
        // Commit the corner. Combine sink fires applyCompactLayout, which
        // also goes through ignoringProgrammaticMove via its own
        // wrapped setFrame, so no extra snap is scheduled.
        if nav.compactCorner != corner {
            nav.compactCorner = corner
            ConfigFile.write(key: "STACKNUDGE_COMPACT_CORNER",
                             value: corner.rawValue)
        }
    }

    // Free-placement drop: clamp the released origin into the free-placement
    // bounds (full width, down to the Dock at the bottom, capped below the menu
    // bar at the top) so nothing hangs off-screen but the pill can rest at Dock
    // level. Settle the window there if the clamp moved it, then persist. No
    // snap animation — the pill stays where the user let go.
    private func persistCompactFreePosition() {
        guard nav.compactMode, !nav.compactExpanded else { return }
        let bounds = freePlacementBounds(on: screenForFreeOrigin(panel.frame.origin,
                                                                 size: panel.frame.size))
        let clamped = CompactPlacement.clamp(origin: panel.frame.origin,
                                             size: panel.frame.size,
                                             into: bounds,
                                             inset: Self.compactWidgetInset)
        if clamped != panel.frame.origin {
            ignoringProgrammaticMove = true
            panel.setFrame(NSRect(origin: clamped, size: panel.frame.size),
                           display: true, animate: false)
            ignoringProgrammaticMove = false
        }
        nav.setCompactFreeOrigin(clamped)
    }

    // Snap toggled. On ENABLE: pick the corner nearest the pill's last floating
    // spot (its saved free origin — the panel is expanded in Settings when the
    // toggle flips, so its live frame isn't the pill's) and persist it, so the
    // pill lands there on next collapse. On DISABLE: pin the free origin to the
    // pill's current resting corner so it stays put instead of jumping to a
    // stale free spot. Either way, re-lay-out.
    private func handleSnapModeChange(_ snap: Bool) {
        let size = compactWidgetSizeForMode
        if snap {
            let origin = nav.compactFreeOrigin
                ?? cornerOrigin(for: size, corner: nav.compactCorner)
            let visible = screenForFreeOrigin(origin, size: size).visibleFrame
            let center = NSPoint(x: origin.x + size.width / 2,
                                 y: origin.y + size.height / 2)
            let corner = CompactPlacement.nearestCorner(toCenter: center, in: visible)
            if nav.compactCorner != corner {
                nav.compactCorner = corner
                ConfigFile.write(key: "STACKNUDGE_COMPACT_CORNER",
                                 value: corner.rawValue)
            }
        } else {
            // Seed the free origin from the pill's current resting corner so it
            // stays put. Resolve against the panel's own screen, not the cursor's
            // (Settings is keyboard-driven, so on multi-monitor the cursor may be
            // on a different display than the widget).
            nav.setCompactFreeOrigin(
                cornerOrigin(for: size, corner: nav.compactCorner, on: panel.screen))
        }
        applyCompactLayout(snap: snap)
    }

    // The region a free-placed pill may occupy on `screen`: full width, down to
    // the physical bottom (Dock level) but capped just below the menu bar.
    private func freePlacementBounds(on screen: NSScreen) -> NSRect {
        CompactPlacement.placementBounds(frame: screen.frame,
                                         visibleFrame: screen.visibleFrame)
    }

    // The screen a free-placed pill at `origin` lives on — the one containing
    // the pill's centre — so it stays on its own display regardless of where
    // the cursor is. Falls back to the cursor's screen when the centre is on
    // no connected screen (e.g. a monitor was unplugged).
    private func screenForFreeOrigin(_ origin: NSPoint, size: NSSize) -> NSScreen {
        let center = NSPoint(x: origin.x + size.width / 2,
                             y: origin.y + size.height / 2)
        if let idx = CompactPlacement.frameIndex(containing: center,
                                                 in: NSScreen.screens.map(\.frame)) {
            return NSScreen.screens[idx]
        }
        return activeScreen()
    }

    private func compactCornerOrigin(for size: NSSize) -> NSPoint {
        cornerOrigin(for: size, corner: nav.compactCorner)
    }

    // Origin for free-placement mode: the saved free position, clamped into the
    // free-placement bounds of the screen that contains it (full width, down to
    // the Dock at the bottom, capped below the menu bar at the top). So it can
    // rest at Dock level but nothing hangs off-screen; a resolution change or
    // unplugged monitor still pulls it back on-screen. Falls back to the current
    // corner the first time free mode is entered.
    private func resolvedFreeOrigin(for size: NSSize) -> NSPoint {
        let saved = nav.compactFreeOrigin
            ?? cornerOrigin(for: size, corner: nav.compactCorner)
        let bounds = freePlacementBounds(on: screenForFreeOrigin(saved, size: size))
        return CompactPlacement.clamp(origin: saved, size: size,
                                      into: bounds,
                                      inset: Self.compactWidgetInset)
    }

    private func cornerOrigin(for size: NSSize, corner: CompactCorner,
                              on screen: NSScreen? = nil) -> NSPoint {
        let visible = (screen ?? activeScreen()).visibleFrame
        let inset = Self.compactWidgetInset
        switch corner {
        case .topLeft:
            return NSPoint(x: visible.minX + inset,
                           y: visible.maxY - size.height - inset)
        case .topRight:
            return NSPoint(x: visible.maxX - size.width - inset,
                           y: visible.maxY - size.height - inset)
        case .bottomLeft:
            return NSPoint(x: visible.minX + inset,
                           y: visible.minY + inset)
        case .bottomRight:
            return NSPoint(x: visible.maxX - size.width - inset,
                           y: visible.minY + inset)
        }
    }

    // MARK: - Bootstrap (first-launch install)

    // Run Bootstrap.install on a background queue, stream progress lines
    // into nav.bootstrapLog so the wizard updates live. Switch phase to
    // .done on success, .failed on error.
    private func runBootstrap() {
        let agents = nav.bootstrapSelectedAgents
        nav.bootstrapPhase = .installing
        nav.bootstrapLog = ""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try Bootstrap.install(agents: agents) { line in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        let prefix = self.nav.bootstrapLog.isEmpty ? "" : "\n"
                        self.nav.bootstrapLog += prefix + line
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    self?.nav.bootstrapPhase = .done
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.nav.bootstrapPhase = .failed(
                        (error as? LocalizedError)?.errorDescription
                            ?? error.localizedDescription
                    )
                }
            }
        }
    }

    // MARK: - Uninstall

    // Switch to the uninstall confirmation view from anywhere in Settings.
    private func beginUninstallFlow() {
        nav.uninstallPhase = .confirm
        nav.uninstallLog = ""
        nav.mode = .uninstall
    }

    // User confirmed uninstall. Run Bootstrap.uninstall on a background
    // queue. The final step (recycle + NSApp.terminate) is dispatched
    // from inside Bootstrap.uninstall so the app exits cleanly.
    private func runUninstall() {
        nav.uninstallPhase = .uninstalling
        nav.uninstallLog = ""

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try Bootstrap.uninstall { line in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        let prefix = self.nav.uninstallLog.isEmpty ? "" : "\n"
                        self.nav.uninstallLog += prefix + line
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.nav.uninstallPhase = .failed(
                        (error as? LocalizedError)?.errorDescription
                            ?? error.localizedDescription
                    )
                }
            }
        }
    }

    // MARK: - Quota polling

    // Fires the quota probes on a recurring timer. Cadence varies: 60s while the
    // panel is visible (keeps the Usage tab feeling alive), longer when
    // hidden (default 5 min, configurable via STACKNUDGE_USAGE_POLL_MIN).
    // Re-evaluating on every tick keeps the timer schedule responsive to
    // the panel being shown/hidden.
    private static let quotaPollVisibleInterval: TimeInterval = 60
    private var quotaPollHiddenInterval: TimeInterval {
        let mins = Double(ConfigFile.read()["STACKNUDGE_USAGE_POLL_MIN"] ?? "") ?? 5
        return max(60, mins * 60)  // floor at 60s to avoid hammering the endpoint
    }

    private var quotaTrackingEnabled: Bool {
        ConfigFile.bool(ConfigFile.read(), "STACKNUDGE_QUOTA_TRACKING", default: true)
    }

    private func startQuotaPolling() {
        runQuotaProbe()
        scheduleNextQuotaPoll()
    }

    // In compact mode the pill IS the panel window and is never ordered out, so
    // `panel.isVisible` alone pinned every widget user to the 60s interval and
    // made Settings → Poll frequency a no-op. A collapsed pill counts as
    // background. Static so the test target can reach it.
    static func quotaPollInterval(visible: Bool,
                                  compactMode: Bool,
                                  compactExpanded: Bool,
                                  hiddenInterval: TimeInterval) -> TimeInterval {
        let showingUsage = visible && (!compactMode || compactExpanded)
        return showingUsage ? quotaPollVisibleInterval : hiddenInterval
    }

    private func scheduleNextQuotaPoll() {
        quotaTimer?.invalidate()
        // Schedule unconditionally so a re-enable from Settings picks up
        // again on the next tick without needing an explicit start call.
        // The probe itself bails when tracking is off.
        let interval = Self.quotaPollInterval(visible: panel.isVisible,
                                              compactMode: nav.compactMode,
                                              compactExpanded: nav.compactExpanded,
                                              hiddenInterval: quotaPollHiddenInterval)
        quotaTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            self?.runQuotaProbe()
            self?.scheduleNextQuotaPoll()
        }
    }

    // Re-times the poller when the usage surface appears or goes away, and syncs
    // on open. Without it the cadence only changed on the next tick, so summoning
    // the panel could show data a full hidden interval old.
    private func usageSurfaceDidChange() {
        let showingUsage = panel.isVisible && (!nav.compactMode || nav.compactExpanded)
        // Claude's own timestamp, not the shared one — Codex and Antigravity are
        // local reads that succeed every tick and would mask a failing probe.
        // `quotaSyncing` covers two entry points firing in the same run loop pass,
        // before an in-flight probe has moved the timestamp.
        if showingUsage, !nav.quotaSyncing {
            let age = nav.quotaClaudeLastUpdated.map { Date().timeIntervalSince($0) }
            if age == nil || age! >= Self.quotaPollVisibleInterval {
                runQuotaProbe()
            }
        }
        scheduleNextQuotaPoll()
    }

    private func runQuotaProbe() {
        guard quotaTrackingEnabled else { return }
        nav.quotaSyncing = true
        // Claude quota comes from the `claude` CLI (`claude --print /usage`),
        // which reads its own keychain, or from Claude Code's cache of the same
        // answer in ~/.claude.json — our process never touches the keychain or
        // hits Anthropic's API directly. A soft-fail (no bucket line we map, and no
        // newer reading in the cache) holds the prior snapshot; a hard-fail (no
        // `claude` on PATH, spawn/timeout, or unparseable envelope) surfaces an
        // error in the Usage tab. A login switch drops the held snapshot first.
        claudeCliQuotaProbe.fetch { [weak self] snapshot in
            guard let self else { return }
            self.nav.quotaSyncing = false
            if self.claudeCliQuotaProbe.accountChanged {
                // Every branch below holds the last snapshot on a failed tick,
                // which after a login switch would keep the previous account's
                // numbers on screen indefinitely. Its alert peaks go with it, or
                // the new account only alerts once it passes the old one's.
                self.nav.quota = nil
                self.nav.quotaClaudeLastUpdated = nil
                self.nav.quotaUpdatedAt[.claude] = nil
                self.nav.quotaErrors[.claude] = nil
                // The default login's own keys: the others are prefixed (see
                // quotaAlertKeyPrefix) and didn't switch.
                self.quotaLastFired = self.quotaLastFired.filter { $0.key.contains("|") }
            }
            if let snapshot {
                // When the numbers were measured, not when they arrived: a
                // snapshot read from Claude Code's cache is older than this tick.
                let measuredAt = self.claudeCliQuotaProbe.snapshotAsOf ?? Date()
                self.nav.quota = snapshot
                self.nav.quotaErrors[.claude] = nil
                self.nav.quotaLastUpdated = Date()
                self.nav.quotaClaudeLastUpdated = measuredAt
                self.nav.quotaUpdatedAt[.claude] = measuredAt
                self.evaluateQuotaThresholds(snapshot)
            } else if self.claudeCliQuotaProbe.cliMissing {
                // `claude` didn't resolve on PATH. With no prior snapshot, treat
                // that as "not a Claude user" and stay silent — a Codex- or
                // Antigravity-only user never sees a phantom Claude row. But one
                // failed resolution isn't proof of that: PATH under a launched
                // .app differs from a shell's, so a snapshot we already have is
                // better evidence than a single miss. Hold it and mark it stale
                // like every other failure here rather than discarding good data.
                if self.nav.quota == nil {
                    self.nav.quotaClaudeLastUpdated = nil
                    self.nav.quotaErrors[.claude] = nil
                } else {
                    // Naming the real fault: the old text blamed the session, so
                    // a user whose `claude /usage` works fine in a terminal saw
                    // the app contradict them. Set STACKNUDGE_CLAUDE_PATH when
                    // it lives somewhere the probe doesn't look.
                    self.nav.quotaErrors[.claude] =
                        "Can't find the claude CLI — set STACKNUDGE_CLAUDE_PATH if it's installed elsewhere."
                }
            } else if self.claudeCliQuotaProbe.isRateLimited {
                // Soft-fail: hold any prior snapshot. On a cold first probe
                // (no snapshot yet) surface a note so the tab shows that instead
                // of sitting on a bare "Loading…" spinner until the backoff
                // clears. Not worded as a rate limit: the same output comes from
                // accounts whose /usage never prints its limits at all.
                if self.nav.quota == nil {
                    self.nav.quotaErrors[.claude] =
                        "Claude Code didn't report your limits. stack-nudge will ask again in a few minutes."
                }
            } else {
                // Hard-fail: the CLI ran but timed out or its output didn't
                // parse. Hold the last-good snapshot — the error marks it stale
                // in the pane — rather than nulling it, so a single bad tick
                // doesn't drop Claude out of the client list and flicker it back
                // on the next success. quotaClaudeLastUpdated is left untouched so
                // the pane can still say how old the held data is.
                self.nav.quotaErrors[.claude] = "Couldn't refresh — run `claude /usage` to check your session."
            }
        }
        // Codex (ChatGPT-plan) rate limits and the account they belong to, from
        // `codex app-server`, or the newest rollout where that can't answer (see
        // CodexQuotaProbe). Independent of the Anthropic probe above so one
        // failing/absent doesn't suppress the other. No error branch: no snapshot
        // means no rollout, or API-key auth (Codex emits no rate_limits), both
        // "nothing to show", not a failure. There's no signal that distinguishes
        // a genuine Codex break from simply not using it, so surfacing an error
        // would only invent phantom rows for non-Codex users.
        codexQuotaProbe.fetch { [weak self] reading in
            guard let self else { return }
            // Held like the snapshot: a tick that fell back to the rollout
            // doesn't know the account, which doesn't mean it changed.
            if let account = reading.account {
                if self.nav.codexDefaultInfo != account.info { self.nav.codexDefaultInfo = account.info }
                if self.codexDefaultAccount != account.id {
                    // The old account's peaks, or the new one only alerts once
                    // it passes them.
                    let prefix = Self.codexAlertKeyPrefix(nil)
                    self.quotaLastFired = self.quotaLastFired.filter { !$0.key.hasPrefix(prefix) }
                    self.codexDefaultAccount = account.id
                    self.adoptCodexLogins()
                }
            }
            guard let snapshot = reading.snapshot else { return }
            self.nav.codexQuota = snapshot
            self.nav.quotaLastUpdated = Date()
            self.nav.quotaUpdatedAt[.codex] = Date()
            self.evaluateQuotaThresholds(snapshot)
        }
        // Antigravity (agy) usage — read from the running CLI's loopback RPC
        // (localhost only, no auth). Independent of the probes above. Unlike
        // Codex, agy has a real error to tell apart: not running (unreachable)
        // is silent, but answering with a body we can't parse is a break worth
        // surfacing.
        antigravityUsageProbe.fetch { [weak self] result in
            guard let self else { return }
            switch result {
            case .ok(let snapshot):
                self.nav.antigravityQuota = snapshot
                self.nav.quotaErrors[.antigravity] = nil
                self.nav.quotaLastUpdated = Date()
                self.nav.quotaUpdatedAt[.antigravity] = Date()
            case .unparseable:
                self.nav.quotaErrors[.antigravity] =
                    "Couldn't read Antigravity usage — its local endpoint returned something unexpected."
            case .unreachable:
                // agy isn't running. Not in use, not an error — clear any prior
                // note and hold the last snapshot, matching the other probes'
                // "a dropped tick shouldn't flip the UI".
                self.nav.quotaErrors[.antigravity] = nil
            }
        }
        refreshPiUsage()
        refreshOtherClaudeAccounts()
        refreshOtherCodexLogins()
    }

    // Every other Claude login on this machine (see ClaudeConfigDirs) gets the
    // same probe as the default one, run with CLAUDE_CONFIG_DIR, and its own row
    // in the Usage tab. Nothing else refreshes those accounts' usage: Claude
    // Code only writes it to a dir's .claude.json when something asks, and the
    // default probe only ever asks for the default login. The answer also lands
    // in that file, which is where anything else reading usage on this machine,
    // the claude-usage extension included, picks it up.
    private func refreshOtherClaudeAccounts() {
        let lastScan = claudeConfigDirScan
        // Discovery lists dirs, runs ps and reads a .claude.json per dir,
        // hundreds of KB each, so off main.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let scan = lastScan.flatMap {
                Date().timeIntervalSince($0.at) < ClaudeConfigDirs.scanInterval ? $0 : nil
            } ?? (at: Date(), dirs: ClaudeConfigDirs.scan())
            let running = ClaudeConfigDirs.running()
            ClaudeConfigDirs.remember(running)
            let defaultLogin = ClaudeUsageCache.login()
            let dirs = ClaudeConfigDirs.discover(
                found: scan.dirs + ClaudeConfigDirs.remembered() + running,
                defaultAccount: defaultLogin?.id)
            DispatchQueue.main.async {
                guard let self else { return }
                self.claudeConfigDirScan = scan
                guard self.quotaTrackingEnabled else { return }
                if self.nav.claudeDefaultInfo != defaultLogin?.info {
                    self.nav.claudeDefaultInfo = defaultLogin?.info
                }
                self.adoptClaudeLogins(dirs)
                for login in self.nav.claudeLogins {
                    let probe = self.otherClaudeProbes[login.configDir] ?? ClaudeCliQuotaProbe(
                        configDir: login.configDir, cacheMaxAge: ClaudeCliQuotaProbe.otherAccountCacheMaxAge)
                    self.otherClaudeProbes[login.configDir] = probe
                    probe.fetch { [weak self] snapshot in
                        self?.applyClaudeLoginProbe(login, probe: probe, snapshot: snapshot)
                    }
                }
            }
        }
    }

    // A login that's gone (signed out, dir removed, or now the same account as
    // the default) takes its row, its numbers and its alert state with it.
    private func adoptClaudeLogins(_ dirs: [ClaudeConfigDirs.Dir]) {
        let logins = dirs.map { ClaudeLogin(configDir: $0.path, label: $0.label, info: $0.info) }
        let kept = Set(logins.map(\.configDir))
        for gone in nav.claudeLogins where !kept.contains(gone.configDir) {
            forgetClaudeLogin(gone)
        }
        otherClaudeProbes = otherClaudeProbes.filter { kept.contains($0.key) }
        // Compared with the labels and accounts, which == ignores, so a renamed
        // organization or a changed email still reaches the row.
        if logins.map(\.label) != nav.claudeLogins.map(\.label)
            || logins.map(\.info) != nav.claudeLogins.map(\.info)
            || logins != nav.claudeLogins {
            nav.claudeLogins = logins
        }
    }

    private func forgetClaudeLogin(_ login: ClaudeLogin) {
        let client = UsageClient.claudeLogin(login)
        nav.claudeLoginQuotas[login.configDir] = nil
        nav.quotaUpdatedAt[client] = nil
        nav.quotaErrors[client] = nil
        quotaLastFired = quotaLastFired.filter { !$0.key.hasPrefix(Self.quotaAlertKeyPrefix(login)) }
    }

    // The default probe's handling, per login. No missing-CLI branch: the
    // default probe reports that once for every Claude row, and a login whose
    // dir can't be probed has no row until it can.
    private func applyClaudeLoginProbe(_ login: ClaudeLogin, probe: ClaudeCliQuotaProbe,
                                       snapshot: QuotaSnapshot?) {
        // Gone while the probe ran.
        guard nav.claudeLogins.contains(login) else { return }
        let client = UsageClient.claudeLogin(login)
        if probe.accountChanged { forgetClaudeLogin(login) }
        if let snapshot {
            let measuredAt = probe.snapshotAsOf ?? Date()
            nav.claudeLoginQuotas[login.configDir] = snapshot
            nav.quotaErrors[client] = nil
            nav.quotaUpdatedAt[client] = measuredAt
            evaluateQuotaThresholds(snapshot, login: login)
        } else if probe.cliMissing {
            return
        } else if probe.isRateLimited {
            if nav.claudeLoginQuotas[login.configDir] == nil {
                nav.quotaErrors[client] = "Claude Code didn't report this login's limits. stack-nudge will ask again in a few minutes."
            }
        } else {
            nav.quotaErrors[client] =
                "Couldn't refresh. Run `CLAUDE_CONFIG_DIR=\(login.configDir) claude /usage` to check this login."
        }
    }

    // Every other Codex login on this machine (see CodexHomes) gets the default
    // one's app-server exchange with CODEX_HOME set, at most every
    // CodexHomes.refreshInterval, and its own row in the Usage tab once its
    // account/read says who it is.
    private func refreshOtherCodexLogins() {
        let lastScan = codexHomeScan
        // Lists dirs and runs ps, so off main.
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let scan = lastScan.flatMap {
                Date().timeIntervalSince($0.at) < CodexHomes.scanInterval ? $0 : nil
            } ?? (at: Date(), dirs: CodexHomes.scan())
            let running = CodexHomes.running()
            CodexHomes.remember(running)
            let homes = CodexHomes.candidates(found: scan.dirs + CodexHomes.remembered() + running)
            DispatchQueue.main.async {
                guard let self else { return }
                self.codexHomeScan = scan
                guard self.quotaTrackingEnabled else { return }
                let kept = Set(homes)
                self.codexHomes = homes
                self.otherCodexProbes = self.otherCodexProbes.filter { kept.contains($0.key) }
                self.codexHomeAccounts = self.codexHomeAccounts.filter { kept.contains($0.key) }
                self.codexHomeSnapshots = self.codexHomeSnapshots.filter { kept.contains($0.key) }
                self.lastCodexAlertAt = self.lastCodexAlertAt.filter { kept.contains($0.key) }
                self.adoptCodexLogins()
                for home in homes {
                    let probe = self.otherCodexProbes[home]
                        ?? CodexQuotaProbe(codexHome: home, minInterval: CodexHomes.refreshInterval)
                    self.otherCodexProbes[home] = probe
                    probe.fetch { [weak self] reading in
                        self?.applyCodexHomeReading(home, reading: reading)
                    }
                }
            }
        }
    }

    private func applyCodexHomeReading(_ home: String, reading: CodexQuotaProbe.Reading) {
        // Gone while the probe ran.
        guard codexHomes.contains(home) else { return }
        if let account = reading.account {
            // A held snapshot is the previous account's.
            if codexHomeAccounts[home]?.id != account.id { codexHomeSnapshots[home] = nil }
            codexHomeAccounts[home] = account
        }
        if let snapshot = reading.snapshot { codexHomeSnapshots[home] = (snapshot, reading.measuredAt) }
        adoptCodexLogins()
        // Only a fresh reading: a held one was evaluated when it came in.
        if let snapshot = reading.snapshot, let login = nav.codexLogins.first(where: { $0.codexHome == home }),
           reading.measuredAt != lastCodexAlertAt[home] {
            lastCodexAlertAt[home] = reading.measuredAt
            evaluateQuotaThresholds(snapshot, login: login)
        }
    }

    // Recomputes the extra Codex rows from what the probes last said. A login
    // that's gone (signed out, dir removed, or now the default's account) takes
    // its row, numbers and alert state with it. One whose home is now signed in
    // to another account keeps its row, but the old account's numbers and alert
    // state go first.
    private func adoptCodexLogins() {
        let logins = CodexHomes.logins(candidates: codexHomes, accounts: codexHomeAccounts,
                                       defaultAccount: codexDefaultAccount)
        let previous = Dictionary(nav.codexLogins.map { ($0.codexHome, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Set(logins.map(\.codexHome))
        for gone in nav.codexLogins where !kept.contains(gone.codexHome) {
            forgetCodexLogin(gone)
        }
        for login in logins {
            if let before = previous[login.codexHome], before.account != login.account {
                forgetCodexLogin(before)
            }
        }
        // Compared field by field, since == only looks at the home.
        if logins.map(\.label) != nav.codexLogins.map(\.label)
            || logins.map(\.info) != nav.codexLogins.map(\.info)
            || logins.map(\.account) != nav.codexLogins.map(\.account)
            || logins != nav.codexLogins {
            nav.codexLogins = logins
        }
        for login in logins {
            guard let held = codexHomeSnapshots[login.codexHome],
                  nav.codexLoginQuotas[login.codexHome] != held.snapshot
                    || nav.quotaUpdatedAt[.codexLogin(login)] != held.at
            else { continue }
            nav.codexLoginQuotas[login.codexHome] = held.snapshot
            nav.quotaUpdatedAt[.codexLogin(login)] = held.at
        }
    }

    private func forgetCodexLogin(_ login: CodexLogin) {
        let client = UsageClient.codexLogin(login)
        nav.codexLoginQuotas[login.codexHome] = nil
        nav.quotaUpdatedAt[client] = nil
        nav.quotaErrors[client] = nil
        let prefix = Self.codexAlertKeyPrefix(login)
        quotaLastFired = quotaLastFired.filter { !$0.key.hasPrefix(prefix) }
    }

    // Pi budget, read from pi's own transcripts with no network and no CLI.
    // Unlike the probes above there's no failure to surface: the denominators
    // are the user's own (see PiBudget). Also run on a budget change in
    // Settings, which is why it sits outside runQuotaProbe.
    private func refreshPiUsage() {
        guard quotaTrackingEnabled else { return }
        piUsageProbe.fetch(budget: nav.piBudget) { [weak self] snapshot in
            self?.nav.applyPiSnapshot(snapshot)
        }
    }

    // Public hook for the Usage tab's "Sync now" keystroke.
    // R in the Usage tab. Re-probes the live quota and re-reads the transcript
    // history — the graph is derived from files that may have grown since the
    // last scan, and the freshness window would otherwise skip it.
    func syncQuotaNow() {
        runQuotaProbe()
        nav.refreshUsageSeries(force: true)
    }

    // MARK: - Usage tab detail scrolling

    // SwiftUI's ScrollView has no programmatic delta-scroll API, so walk the
    // AppKit hierarchy to the underlying NSScrollView and nudge its clip view.
    // The pane is whichever of the Usage detail or the Outcomes overview is
    // showing; see VerticalScrollPane for why it isn't simply the first match.
    private func scrollDetailBy(_ dy: CGFloat) {
        guard let scrollView = VerticalScrollPane.find(in: panel.contentView),
              let doc = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = min(max(0, origin.y + dy), maxY)
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }

    // ⌘↑/↓ in a pure-scroll detail pane (no selection to move): jump the clip
    // view to the very top or bottom.
    private func scrollDetailToEdge(top: Bool) {
        guard let scrollView = VerticalScrollPane.find(in: panel.contentView),
              let doc = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, doc.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = top ? 0 : maxY
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }

    // User-triggered update check with transient row feedback. Sets
    // .checking immediately, swaps to .upToDate / .failed on response
    // (the .updateAvailable path doesn't need transient feedback — the
    // pinned "Update to vX.Y.Z" row at the top is its own signal), and
    // auto-clears back to .idle after a few seconds.
    private func runUserUpdateCheck() {
        nav.updateCheckStatus = .checking
        // Minimum visible duration for the "Checking…" flash. Without
        // it, a sub-second network call would swap status faster than
        // the user can perceive, leaving the click feeling silent.
        let started = Date()
        let minChecking: TimeInterval = 0.6
        updateChecker?.check { [weak self] result in
            guard let self else { return }
            let elapsed = Date().timeIntervalSince(started)
            let delay = max(0, minChecking - elapsed)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self else { return }
                switch result {
                case .updateAvailable: self.nav.updateCheckStatus = .updateAvailable
                case .upToDate:        self.nav.updateCheckStatus = .upToDate
                case .failed:          self.nav.updateCheckStatus = .failed
                }
                // Auto-clear so the row label returns to neutral on the
                // next visit. 3s is long enough to notice, short enough
                // not to mislead a later glance.
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
                    guard let self else { return }
                    if self.nav.updateCheckStatus != .checking {
                        self.nav.updateCheckStatus = .idle
                    }
                }
            }
        }
    }

    // Fire a banner each time a tier crosses into a new 5% bucket at or
    // above the user's configured threshold. With threshold=80, the user
    // sees one alert at 80%, one at 85%, one at 90%, etc. — never more
    // than once per bucket. Buckets reset when we detect a sharp drop in
    // utilization (period rollover).
    //
    // Previous logic used the tier's `resets_at` to detect rollover, but
    // the 5-hour window's reset is a rolling timestamp that advances on
    // every poll, which caused spurious re-fires every few minutes.
    private static let quotaBucketSize: Int = 5
    private static let quotaResetDropThreshold: Double = 30   // pp

    // An extra login's alert state is kept beside the default one's under its
    // own prefix, so each login climbs through the buckets on its own numbers.
    static func quotaAlertKeyPrefix(_ login: ClaudeLogin) -> String { "\(login.configDir)|" }

    // Codex's, default login and every other, under prefixes no Claude key
    // shares. Each has a "|" so a switch of the default Claude login, which
    // clears every key without one, leaves them be.
    static func codexAlertKeyPrefix(_ login: CodexLogin?) -> String {
        login.map { "codex:\($0.codexHome)|" } ?? "codex|"
    }

    // `login` is nil for the default one, whose banners stay as they were; any
    // other names itself, or two logins at 80% would read as one.
    private func evaluateQuotaThresholds(_ snapshot: QuotaSnapshot, login: ClaudeLogin? = nil) {
        let tiers: [(name: String, label: String, tier: QuotaTier?)] = [
            ("five_hour",        "Session",         snapshot.fiveHour),
            ("seven_day",        "Weekly",          snapshot.sevenDay),
            ("seven_day_opus",   "Weekly (Opus)",   snapshot.sevenDayOpus),
            ("seven_day_sonnet", "Weekly (Sonnet)", snapshot.sevenDaySonnet),
        ]
        let keyPrefix = login.map(Self.quotaAlertKeyPrefix) ?? ""
        evaluateQuotaThresholds(tiers.compactMap { tierName, tierLabel, tier in
            tier.map { (keyPrefix + tierName, login.map { "\($0.label) · \(tierLabel)" } ?? tierLabel, $0) }
        })
    }

    // Codex's banners name Codex, the default login's included. Claude's
    // default ones say only the tier, from before there was a second client to
    // alert on.
    private func evaluateQuotaThresholds(_ snapshot: CodexQuotaSnapshot, login: CodexLogin? = nil) {
        let keyPrefix = Self.codexAlertKeyPrefix(login)
        let client = login.map { "Codex · \($0.label)" } ?? "Codex"
        evaluateQuotaThresholds(snapshot.alertTiers.map {
            (keyPrefix + $0.key, "\(client) · \($0.label)", $0.tier)
        })
    }

    // Each tier's alert state is kept under `name`; `label` is what its banner
    // calls it.
    private func evaluateQuotaThresholds(_ tiers: [(name: String, label: String, tier: QuotaTier)]) {
        guard nav.quotaAlertsEnabled else { return }
        // Respect the global Banner notifications toggle: quota alerts
        // are system-level banners and shouldn't bypass it.
        guard nav.bannerEnabled else { return }
        let threshold = Double(nav.quotaAlertThreshold)

        let bucketSize = Self.quotaBucketSize

        for (name, label, tier) in tiers {
            var state = quotaLastFired[name] ?? (maxBucketFired: 0, peakUtil: 0)

            // Heuristic period-rollover: a >30 pp drop from our running
            // peak means a window rolled over (or the user is on a fresh
            // billing cycle). Clear the bucket gate so future climbs
            // alert again.
            if state.peakUtil - tier.utilization > Self.quotaResetDropThreshold {
                state = (maxBucketFired: 0, peakUtil: tier.utilization)
            } else {
                state.peakUtil = max(state.peakUtil, tier.utilization)
            }

            // Current 5% bucket: floor utilization to the nearest 5.
            let currentBucket = (Int(tier.utilization) / bucketSize) * bucketSize
            if currentBucket >= Int(threshold), currentBucket > state.maxBucketFired {
                postQuotaBanner(label: label,
                                percent: Int(tier.utilization.rounded()),
                                resetsAt: tier.resetsAt)
                mcpServer?.emit("quota.threshold", data: MCPAppEvents.quota(label: label,
                                                                            percent: Int(tier.utilization.rounded()),
                                                                            resetsAt: tier.resetsAt))
                state.maxBucketFired = currentBucket
            }
            quotaLastFired[name] = state
        }
    }

    private func postQuotaBanner(label: String, percent: Int, resetsAt: Date?) {
        let body: String
        if let resetsAt, let resetLabel = QuotaReset.fullLabel(until: resetsAt) {
            body = "\(percent)% used. Resets \(resetLabel)."
        } else {
            body = "\(percent)% used."
        }
        let content = UNMutableNotificationContent()
        content.title = "\(label) quota at \(percent)%"
        content.body  = body
        content.categoryIdentifier = "STOP"
        let req = UNNotificationRequest(identifier: UUID().uuidString,
                                        content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    // MARK: - UNUserNotificationCenter

    private func setupNotificationCenter() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        // Request permission (shows the system dialog once; subsequent calls are no-ops).
        center.requestAuthorization(options: [.alert]) { _, _ in }

        // Register categories: STOP (no actions) and PERMISSION with Allow +
        // two snooze options. macOS surfaces the first action as a primary
        // button on the banner and collapses the rest into the chevron
        // expansion automatically once the action count exceeds two.
        let allow = UNNotificationAction(identifier: "ALLOW",
                                          title: "Allow", options: [])
        let deny = UNNotificationAction(identifier: "DENY",
                                         title: "Deny", options: [])
        let snooze5 = UNNotificationAction(identifier: "SNOOZE_5M",
                                            title: "Snooze 5 min", options: [])
        let snooze15 = UNNotificationAction(identifier: "SNOOZE_15M",
                                             title: "Snooze 15 min", options: [])
        // .customDismissAction routes a swipe-away through didReceive (as
        // UNNotificationDismissActionIdentifier) so we can resolve a blocking
        // permission's FIFO instead of leaving the hook hung to its timeout.
        let permCategory = UNNotificationCategory(identifier: "PERMISSION",
                                                   actions: [allow, deny, snooze5, snooze15],
                                                   intentIdentifiers: [],
                                                   options: [.customDismissAction])
        let stopCategory = UNNotificationCategory(identifier: "STOP",
                                                   actions: [],
                                                   intentIdentifiers: [],
                                                   options: [])
        center.setNotificationCategories([permCategory, stopCategory])
    }

    // Fire the user-facing cues (chime + voice + banner) for an incoming
    // event. Audio used to live in notify.sh (`afplay` and `stackvox say`
    // forked from the shell hook), but that meant quitting stack-nudge
    // didn't stop the bell — bash had already detached the child. Owning
    // playback here means Speaker.stopAllAudio() on quit silences us.
    //
    // Mute-when-focused: when the user is staring at the source editor
    // window we suppress the banner + voice, keeping only a subtle chime —
    // unless voice is on, in which case we stay fully silent (voice
    // replaces the chime in the existing UX contract).
    //
    // If STACKNUDGE_ACTIVATE_IMMEDIATELY is set, focus the source editor
    // right away without waiting for the user to click; we skip cues
    // entirely in that flow since the editor jump is the signal.
    // Every transcript read goes through one serial queue. These loops fan out
    // per active session, and on the global concurrent queue that meant N
    // simultaneous reads: with a dozen live agents that was enough concurrent
    // work to starve the utility pool (the same thread explosion
    // ProcessOutput.run documents at its own spawn site) and to stack N files'
    // worth of parsing into a single peak. Serialised, N sessions cost one read
    // at a time; stats arrive a beat apart rather than together, which no
    // caller can observe.
    private static let transcriptQueue = DispatchQueue(label: "stack-nudge.transcript-stats",
                                                      qos: .utility)

    // Re-read the Claude Code transcript referenced by an incoming
    // event and publish updated context-window stats to nav. Runs off-main
    // because it touches the disk at all; the final assignment hops back to
    // main so SwiftUI re-renders cleanly.
    // Refresh transcript stats for every known claude session whose
    // sidecar gave us a sessionId. Triggered when meaningful SessionStore
    // state changes, so stats stay current without rereading transcripts
    // for elapsed-time-only poll updates.
    private func refreshAllClaudeStats() {
        for session in sessions.sessions
            where session.agent == "claude" && session.status == .active
        {
            guard let id = session.claudeSessionID,
                  let project = session.projectPath
            else { continue }
            let path = Self.transcriptPath(projectPath: project, sessionID: id)
            Self.transcriptQueue.async { [weak self] in
                guard let stats = TranscriptReader.read(path: path) else { return }
                DispatchQueue.main.async {
                    self?.nav.claudeSessionStats[id] = stats
                    self?.evaluateContextThreshold(sessionID: id, stats: stats)
                }
            }
        }

        // Non-sidecar agents (Codex): re-read from the transcript path learned
        // from their hook events, keyed by PID. Keeps stats live and repopulates
        // them after EventStore pruning / panel navigation, mirroring the
        // Claude path above (which is driven by the per-pid sidecar).
        for session in sessions.sessions where session.status == .active {
            guard session.agent != "claude",
                  let ref = nav.transcriptRefByPID[session.pid]
            else { continue }
            Self.transcriptQueue.async { [weak self] in
                guard let stats = TranscriptReader.read(path: ref.path) else { return }
                DispatchQueue.main.async {
                    self?.nav.claudeSessionStats[ref.sessionID] = stats
                    self?.evaluateContextThreshold(sessionID: ref.sessionID, stats: stats)
                }
            }
        }

        // pi: no sidecar and (until a pi extension pushes events) no hook event,
        // but its session file is locatable on disk by cwd, so bind + read stats
        // directly like Claude — no event required. Skipped once a hook event has
        // seeded a transcript ref for the PID, which the loop above then owns.
        for session in sessions.sessions
            where session.agent == "pi"
                && session.status == .active
                && nav.transcriptRefByPID[session.pid] == nil
        {
            guard let id = session.claudeSessionID,
                  let project = session.projectPath
            else { continue }
            Self.transcriptQueue.async { [weak self] in
                guard let ref = PiTranscriptReader.locate(cwd: project),
                      let stats = TranscriptReader.read(path: ref.path)
                else { return }
                DispatchQueue.main.async {
                    self?.nav.claudeSessionStats[id] = stats
                    self?.evaluateContextThreshold(sessionID: id, stats: stats)
                }
            }
        }
    }

    // Claude Code stores transcripts at:
    //   ~/.claude/projects/<slug>/<session-uuid>.jsonl
    // where the slug is the absolute project path with '/' replaced by '-'.
    private static func transcriptPath(projectPath: String, sessionID: String) -> String {
        let slug = projectPath.replacingOccurrences(of: "/", with: "-")
        return "\(NSHomeDirectory())/.claude/projects/\(slug)/\(sessionID).jsonl"
    }

    // Which model a handoff row should carry after a fresh reading.
    //
    // A nil reading means "I could not find the model", never "the model became
    // nothing" — no agent can express the latter — so it must not erase what a
    // previous Stop established. This matters because nil is now a routine
    // outcome rather than a hypothetical one: a Codex rollout with no
    // turn_context line has no model to find anywhere, and the model search is
    // capped (CodexTranscriptReader.modelSearchBudget), so 40 of the rollouts
    // on this machine (293 at the time of measuring) report nil on every read.
    //
    // Unlike `record.ticket` just above the call site, whose comment reasons
    // that "nil is fine — the rollup re-derives from the branch at display",
    // `record.model` has no fallback anywhere: Insights reads it directly
    // (Insights.swift:165) and simply drops the row from the by-model
    // breakdown, while the by-agent and by-bucket totals on the same screen
    // still count it — so the two charts stop agreeing and nothing says why.
    // Keeping the last known model IS the self-correcting answer here, because
    // the next Stop that does find a turn_context overwrites it.
    static func mergedModel(existing: String?, incoming: String?) -> String? {
        incoming ?? existing
    }

    private func refreshTranscriptStats(for event: NudgeEvent) {
        guard let sessionID = event.claudeSessionID,
              let path = event.transcriptPath, !path.isEmpty
        else { return }
        // Cache the (session id, path) by agent PID so non-sidecar agents
        // (Codex) resolve + re-read stats without depending on this event
        // still being in the event list later.
        if let pid = event.agentPID, pid > 0 {
            nav.transcriptRefByPID[pid] = TranscriptRef(sessionID: sessionID, path: path)
        }
        Self.transcriptQueue.async { [weak self] in
            guard let stats = TranscriptReader.read(path: path) else { return }
            DispatchQueue.main.async {
                self?.nav.claudeSessionStats[sessionID] = stats
                self?.evaluateContextThreshold(sessionID: sessionID, stats: stats)
            }
        }
    }

    // Persist a per-session handoff record at Stop (Claude + Codex — agy has no
    // Stop hook). Resolves git repo/branch + ticket + the latest token usage
    // off-main, then upserts the session's row in the ledger. This is the basis
    // for the per-ticket usage rollup. Non-git directories are skipped — there's
    // nothing to attribute to a repo/ticket.
    private func captureHandoff(for event: NudgeEvent) {
        guard event.kind == .stop else { return }
        guard let sessionID = event.claudeSessionID else {
            return dropHandoff(.missingSessionID, agent: event.agent)
        }
        guard let cwd = event.projectPath, !cwd.isEmpty else {
            return dropHandoff(.missingProjectPath, agent: event.agent)
        }
        let agent = Agent.canonical(event.agent)
        let providedTranscriptPath = event.transcriptPath
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let repoRoot = Self.gitValue(cwd, ["rev-parse", "--show-toplevel"]) else {
                DispatchQueue.main.async { self?.dropHandoff(.notAGitRepo, agent: agent) }
                return
            }
            // Codex's Stop hook may omit transcript_path; derive the rollout from
            // the session id (its filename embeds it) so codex records carry
            // token/model stats rather than landing token-less.
            let transcriptPath = providedTranscriptPath
                ?? (agent == "codex" ? CodexTranscriptReader.rolloutPath(forSessionID: sessionID) : nil)
            let branch = Self.gitValue(cwd, ["rev-parse", "--abbrev-ref", "HEAD"])
            // Only consider the subject of a commit *unique to this branch*
            // (base..HEAD). The absolute last commit may already be on main —
            // e.g. an ENG-689 commit — and must not be attributed to the
            // current, still-uncommitted ENG-688 work. No base / no branch-local
            // commit ⇒ no commit subject ⇒ fall back to the branch alone.
            let baseSha = OutcomeWatcher.resolveBaseSha { Self.gitValue(cwd, $0) }
            let commitSubject = baseSha.flatMap {
                Self.gitValue(cwd, ["log", "-1", "--format=%s", "\($0)..HEAD"])
            }
            let ticket = TicketAttribution.ticket(branch: branch, commitSubject: commitSubject)
            let stats = transcriptPath.flatMap { TranscriptReader.read(path: $0) }
            let snapshot = GitSnapshot.capture(cwd: cwd) { Self.gitValue($0, $1) }
            DispatchQueue.main.async { [weak self] in
                HandoffLedger.shared.upsert(sessionID: sessionID, branch: branch, agent: agent) { record in
                    record.repoRoot = repoRoot
                    record.branch = branch
                    // Re-derive every Stop (not derive-once): git state evolves
                    // within a session, so the latest derivation is the most
                    // accurate and lets a misattributed row self-correct. nil is
                    // fine — the rollup re-derives from the branch at display.
                    record.ticket = ticket
                    if let stats {
                        record.model = Self.mergedModel(existing: record.model,
                                                        incoming: stats.model)
                        // Fold the reading into a running total so a compacted
                        // session reflects its real effort, not just the
                        // post-compaction remainder (see ContextTokens.fold).
                        let folded = ContextTokens.fold(total: record.contextTokens,
                                                        lastReading: record.lastContextReading,
                                                        newReading: stats.tokens)
                        record.contextTokens = folded.total
                        record.lastContextReading = folded.lastReading
                    }
                    if let snapshot {
                        record.headCommit = snapshot.headCommit
                        record.filesChanged = snapshot.filesChanged
                        record.insertions = snapshot.insertions
                        record.deletions = snapshot.deletions
                    }
                }
                // Nudge the Tickets tab + its tab-strip count to re-read the
                // ledger so a session shows up live while the panel is open.
                self?.nav.handoffsRevision += 1
                self?.refreshOutcomes(inRepoOf: repoRoot)
            }
        }
    }

    // Account for a Stop that produced no ledger row: one stderr line (launchd
    // redirects it to ~/.stack-nudge/app.log) plus a counter the Tickets empty
    // state reads, so a broken payload is visible in the UI instead of looking
    // like an idle machine. Main-thread only, like the ledger itself.
    private func dropHandoff(_ reason: HandoffDropReason, agent: String) {
        nav.handoffDrops[reason, default: 0] += 1
        // Working outside a repo is the expected skip, so it stays quiet rather
        // than filling app.log for anyone running an agent in a scratch directory.
        guard reason != .notAGitRepo else { return }
        FileHandle.standardError.write(Data(
            "stack-nudge: dropped \(agent) handoff: \(reason.summary)\n".utf8))
    }

    // Recompute "did it ship?" for every distinct repo+branch in the ledger,
    // off-main (git is slow), then publish to nav for the Tickets tab. Uses the
    // newest record per branch (ledger is newest-first) for the headCommit /
    // uncommitted-at-Stop inputs to the derivation.
    //
    // Grouped by repository, so all the worktrees of one repo load their refs
    // once (one `show-ref`) instead of every branch resolving its own tips and
    // re-walking the base candidates. A ledger collects one root per worktree,
    // and most of them are worktrees of a handful of repos: 453 roots over 24
    // repositories on one machine, 195 of them since deleted. What remains per
    // branch is at most a `merge-base`, and the cache below skips even that
    // when nothing the derivation reads has moved.
    //
    // This full sweep runs when the Tickets or Overview pane appears. A Stop
    // runs `refreshOutcomes(inRepoOf:)` instead: it used to run the sweep, and
    // with a busy machine stopping every half minute that kept git running
    // nearly all the time for repos nobody had touched.
    func refreshOutcomes() { outcomeGate.request() }

    // The one repository a Stop just changed, all its worktrees included,
    // since a commit or a pull in one moves refs every worktree of it reads.
    // Ungated: it's one `show-ref` plus a `merge-base` for whatever moved.
    func refreshOutcomes(inRepoOf repoRoot: String) { sweepOutcomes(onlyRepoOf: repoRoot) }

    private func performRefreshOutcomes() { sweepOutcomes(onlyRepoOf: nil) }

    // Both sweeps run on one serial queue, so a scoped sweep can't overlap a
    // full one and their write-backs reach main in the order they ran.
    private static let outcomeQueue = DispatchQueue(label: "stack-nudge.outcomes", qos: .utility)

    private func sweepOutcomes(onlyRepoOf scopeRoot: String?) {
        var repoOrder: [String] = []
        var branchesByRepo: [String: [(branch: String, head: String?, files: Int)]] = [:]
        var seen = Set<String>()
        for record in HandoffLedger.shared.all() {
            guard let repo = record.repoRoot, let branch = record.branch else { continue }
            guard seen.insert(PanelNav.outcomeKey(repo, branch)).inserted else { continue }
            if branchesByRepo[repo] == nil { repoOrder.append(repo) }
            branchesByRepo[repo, default: []]
                .append((branch, record.headCommit, record.filesChanged ?? 0))
        }
        guard !repoOrder.isEmpty else { return }
        // Snapshot on main, use off-main, write back on main: keeps the cache
        // single-writer without a lock. A full sweep rebuilds it rather than
        // mutating it, so branches that leave the ledger don't accumulate.
        let cache = outcomeCache
        Self.outcomeQueue.async { [weak self] in
            var (groups, unreachable) = OutcomeWatcher.groupByRepository(
                repoOrder, key: OutcomeWatcher.repositoryKey(forWorkingCopy:))
            if let scopeRoot {
                guard let scope = OutcomeWatcher.repositoryKey(forWorkingCopy: scopeRoot) else { return }
                groups = groups.filter { $0.key == scope }
                unreachable = []
            }
            var result: [String: OutcomeStatus] = [:]
            var nextCache: [String: (inputs: OutcomeInputs, status: OutcomeStatus)] = [:]
            func derive(_ repoRoot: String, refs: OutcomeWatcher.RepoRefs, git: ([String]) -> String?) {
                for entry in branchesByRepo[repoRoot] ?? [] {
                    let key = PanelNav.outcomeKey(repoRoot, entry.branch)
                    let inputs = OutcomeWatcher.inputs(
                        branch: entry.branch, refs: refs,
                        headCommit: entry.head, filesChangedAtStop: entry.files)
                    // Every value the ladder reads is in the key, so an unchanged
                    // entry cannot have changed status. A pull, push, commit or
                    // branch delete moves one of them and invalidates it.
                    if let hit = cache[key], hit.inputs == inputs {
                        result[key] = hit.status
                        nextCache[key] = hit
                        continue
                    }
                    let status = OutcomeWatcher.derive(
                        branch: entry.branch, refs: refs, headCommit: entry.head,
                        filesChangedAtStop: entry.files, git: git)
                    result[key] = status
                    nextCache[key] = (inputs, status)
                }
            }
            for group in groups {
                // Any worktree answers for the repository: merge-base compares
                // shas, which every worktree of it resolves the same way.
                let loaded = OutcomeWatcher.loadGroupRefs(roots: group.roots) { Self.gitValue($0, $1) }
                let runIn = loaded?.root ?? group.roots[0]
                let git: ([String]) -> String? = { Self.gitValue(runIn, $0) }
                let shared = loaded?.refs ?? OutcomeWatcher.RepoRefs(shaByRef: [:])
                for repoRoot in group.roots {
                    // HEAD is the one ref a worktree doesn't share, and only a
                    // session run detached (recorded as branch "HEAD") reads it.
                    let readsHead = repoRoot != runIn
                        && (branchesByRepo[repoRoot] ?? []).contains { $0.branch == "HEAD" }
                    let refs = readsHead
                        ? shared.withHead(Self.gitValue(repoRoot, ["rev-parse", "--verify", "HEAD"]))
                        : shared
                    derive(repoRoot, refs: refs, git: git)
                }
            }
            // A deleted worktree has no refs to read. This is what its failed
            // `show-ref` used to produce, without the spawn.
            for repoRoot in unreachable {
                derive(repoRoot, refs: OutcomeWatcher.RepoRefs(shaByRef: [:]), git: { _ in nil })
            }
            DispatchQueue.main.async {
                guard let self else { return }
                if scopeRoot == nil {
                    self.outcomeCache = nextCache
                    self.nav.outcomeByBranch = result
                } else {
                    self.outcomeCache.merge(nextCache) { _, new in new }
                    self.nav.outcomeByBranch.merge(result) { _, new in new }
                }
            }
        }
    }

    // Opt-in (STACKNUDGE_GITHUB): fetch the PR + CI state for each distinct
    // repo+branch via the GitHub GraphQL API with our stored token, off-main,
    // publishing per repo so chips appear as the work resolves. A PR's MERGED
    // state is what closes the squash gap the local OutcomeWatcher can't see.
    // No-op when disabled or not signed in.
    //
    // Grouped by repo rather than walked branch-by-branch: the old shape spawned
    // two `git remote get-url` processes and issued one blocking GraphQL request
    // *per branch*, then wrote a single dictionary key back on main each time. At
    // 249 branches across 37 repos that was ~500 subprocesses, 249 round-trips,
    // and 249 whole-panel re-renders for one refresh. Per repo it's one slug
    // resolution, one batched query per 25 branches, and one publish.
    func refreshPullRequests() { pullRequestGate.request() }

    // Explicit user action (enabling the feature, completing sign-in): skip the
    // window so the chips appear straight away.
    func refreshPullRequestsNow() { pullRequestGate.force() }

    private func performRefreshPullRequests() {
        guard nav.githubLinkingEnabled, nav.githubSignedIn else { return }
        let useGH = nav.githubUseGH
        // Ledger order is newest-first, so repoOrder puts the most recently active
        // repo first and its chips resolve first.
        var repoOrder: [String] = []
        var branchesByRepo: [String: [String]] = [:]
        var seen = Set<String>()
        for record in HandoffLedger.shared.all() {
            guard let repo = record.repoRoot, let branch = record.branch else { continue }
            guard seen.insert(PanelNav.outcomeKey(repo, branch)).inserted else { continue }
            if branchesByRepo[repo] == nil { repoOrder.append(repo) }
            branchesByRepo[repo, default: []].append(branch)
        }
        guard !repoOrder.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            for repoRoot in repoOrder {
                guard let branches = branchesByRepo[repoRoot],
                      let slug = Self.repoSlug(forRepo: repoRoot)
                else { continue }
                let byBranch = GitHubAPI.pullRequests(
                    owner: slug.owner, repo: slug.repo, branches: branches
                ) { body in
                    Self.githubGraphQL(body, useGH: useGH)
                }
                guard !byBranch.isEmpty else { continue }
                let keyed = Dictionary(uniqueKeysWithValues: byBranch.map {
                    (PanelNav.outcomeKey(repoRoot, $0.key), $0.value)
                })
                DispatchQueue.main.async {
                    self?.nav.pullRequestByBranch.merge(keyed) { _, new in new }
                }
            }
        }
    }

    // owner/repo for a working copy — prefer `upstream` (the real mainline in a
    // fork workflow, where PRs live) then `origin`.
    private static func repoSlug(forRepo repoRoot: String) -> (owner: String, repo: String)? {
        for remote in ["upstream", "origin"] {
            if let url = gitValue(repoRoot, ["remote", "get-url", remote]),
               let slug = GitHubAPI.repoSlug(fromRemoteURL: url) {
                return slug
            }
        }
        return nil
    }

    // Every GitHub GraphQL request goes through here: the gh CLI when it is
    // logged in (gh sends its own credential; the app never reads it), else
    // the app's own sign-in token from the Keychain. nil when neither exists.
    static func githubGraphQL(_ body: String, useGH: Bool) -> String? {
        if useGH, GitHubCLI.isLoggedIn() { return GitHubCLI.graphQL(body: body) }
        guard let token = GitHubAuth.token() else { return nil }
        return graphQLPOST(body, token: token)
    }

    // Synchronous GraphQL POST (called from the off-main fetch loop) — blocks on
    // a semaphore so the caller's loop stays simple; 10s ceiling.
    private static func graphQLPOST(_ body: String, token: String) -> String? {
        var request = URLRequest(url: GitHubAPI.graphQLEndpoint)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body.data(using: .utf8)
        var result: String?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, _, _ in
            if let data { result = String(data: data, encoding: .utf8) }
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return result
    }

    // MARK: - GitHub device-flow sign-in

    // Kick off the in-panel device flow: request a code, surface it to the
    // Tickets-tab card, then poll until the user approves (or it expires).
    func startGithubSignIn() {
        guard let clientID = GitHubAuth.clientID() else {
            nav.githubSignIn = .failed("GitHub client ID not configured")
            return
        }
        nav.githubSignIn = .requesting
        GitHubAuth.requestDeviceCode(clientID: clientID) { [weak self] response in
            DispatchQueue.main.async {
                guard let self else { return }
                guard let response else {
                    self.nav.githubSignIn = .failed("Couldn't reach GitHub — try again")
                    return
                }
                self.nav.githubSignIn = .awaitingApproval(
                    userCode: response.userCode, verificationURI: response.verificationURI)
                // Started from Settings or the PRs tab: hand over the code and
                // GitHub's page at once, so all that's left is to paste.
                if self.nav.githubSignInOpensBrowser {
                    self.nav.githubSignInOpensBrowser = false
                    PanelNav.copyGithubCodeAndOpen(code: response.userCode, url: response.verificationURI)
                }
                self.pollGithubSignIn(clientID: clientID,
                                      deviceCode: response.deviceCode,
                                      interval: response.interval,
                                      deadline: Date().addingTimeInterval(TimeInterval(response.expiresIn)))
            }
        }
    }

    func cancelGithubSignIn() { nav.githubSignIn = .idle }

    // One poll per `interval` seconds. Stops if the user cancelled (state left
    // awaitingApproval). On success, stores the token and kicks a PR refresh.
    private func pollGithubSignIn(clientID: String, deviceCode: String, interval: Int, deadline: Date) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(max(1, interval))) { [weak self] in
            guard let self, case .awaitingApproval = self.nav.githubSignIn else { return }
            // Enforce the device code's own expiry (RFC 8628 §3.5) rather than
            // polling forever if the endpoint never returns expired_token.
            if Date() >= deadline {
                self.nav.githubSignIn = .failed("Code expired — try again")
                return
            }
            GitHubAuth.poll(clientID: clientID, deviceCode: deviceCode) { result in
                DispatchQueue.main.async {
                    guard case .awaitingApproval = self.nav.githubSignIn else { return }
                    switch result {
                    case .token(let token):
                        // Signed in only once a token reads back: a save the
                        // Keychain refused must not look like success.
                        switch GitHubAuth.completeSignIn(token: token) {
                        case .failed(let failure):
                            self.nav.githubSignedIn = false
                            self.nav.githubSignIn = .failed(failure)
                            return
                        case .keptOlderToken:
                            self.nav.githubSignInNote = "Couldn't save the new sign-in, still using the earlier one"
                        case .saved:
                            self.nav.githubSignInNote = nil
                        }
                        self.nav.githubSignedIn = true
                        self.nav.githubSignIn = .idle
                        self.refreshPullRequestsNow()
                    case .pending:
                        self.pollGithubSignIn(clientID: clientID, deviceCode: deviceCode, interval: interval, deadline: deadline)
                    case .slowDown(let slower):
                        // RFC 8628: back off by at least 5s; honour a larger server interval.
                        self.pollGithubSignIn(clientID: clientID, deviceCode: deviceCode, interval: max(slower, interval + 5), deadline: deadline)
                    case .expired:
                        self.nav.githubSignIn = .failed("Code expired — try again")
                    case .denied:
                        self.nav.githubSignIn = .failed("Access denied")
                    case .failed(let message):
                        self.nav.githubSignIn = .failed(message)
                    }
                }
            }
        }
    }

    // Run `git -C <cwd> <args>`; trim, and treat non-repo / empty output as nil.
    private static func gitValue(_ cwd: String, _ args: [String]) -> String? {
        let output = ProcessOutput.read("/usr/bin/git", ["-C", cwd] + args)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty, !output.hasPrefix("fatal"),
              !output.contains("not a git repository") else { return nil }
        return output
    }

    // Per-session state for context-threshold dedup. Lives on the
    // controller (not nav) because it's pure bookkeeping for the
    // alert pipeline, not anything the UI observes.
    private var contextAlertLastTokens: [String: Int] = [:]
    private var contextAlertFired: Set<String> = []

    // Decide whether to fire a context-fill banner for this session.
    // Rules:
    //   - Off (threshold = 0) → never fire.
    //   - First time crossing threshold → fire, mark as fired.
    //   - Already fired → skip until re-armed.
    //   - Re-arm: any single-reading drop of ≥20K tokens (compact /
    //     /clear signal); next crossing fires again.
    private func evaluateContextThreshold(sessionID: String, stats: TranscriptStats) {
        let thresholdK = nav.contextAlertThresholdK
        guard thresholdK > 0 else { return }
        // Respect the global Banner notifications toggle — context-fill
        // banners are still system-level notifications and shouldn't fire
        // when the user has turned banners off.
        guard nav.bannerEnabled else { return }
        let threshold = thresholdK * 1_000
        let current = stats.tokens

        if let last = contextAlertLastTokens[sessionID],
           last - current >= ContextTokens.compactDropThreshold {
            contextAlertFired.remove(sessionID)
        }
        contextAlertLastTokens[sessionID] = current

        guard current >= threshold, !contextAlertFired.contains(sessionID) else { return }
        contextAlertFired.insert(sessionID)
        postContextBanner(tokens: current, model: stats.model,
                          sessionLabel: labelForClaudeSession(id: sessionID))
    }

    // Find a user-recognisable label for the session crossing the threshold.
    // Cascade mirrors what the Sessions row shows: customName → meaningful
    // claudeName → project name. Falls back to "a session" if we know
    // nothing (alert still useful, just less specific).
    private func labelForClaudeSession(id: String) -> String {
        guard let session = sessions.sessions.first(where: { $0.claudeSessionID == id })
        else { return "a session" }
        return SessionLabel.displayName(for: session, fallback: "a session",
                                        allowTabTitle: nav.tabTitleNames)
    }

    // Fired once after a notify.sh rewrite when Codex is wired: the rewrite
    // reset Codex's hook trust, so its sessions won't be captured until the user
    // re-trusts. We can't do it for them (Codex has no trust API, only /hooks).
    private func postCodexRetrustBanner() {
        let content = UNMutableNotificationContent()
        content.title = "Codex hooks need re-trusting"
        content.body = "This update changed StackNudge's Codex hooks. Run /hooks in Codex to re-trust its hooks, or Codex sessions won't be captured."
        content.categoryIdentifier = "STOP"
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func postContextBanner(tokens: Int, model: String?, sessionLabel: String) {
        let tokensFmt = "\(Int((Double(tokens) / 1_000).rounded()))K"
        let content = UNMutableNotificationContent()
        content.title = "Context filling up — \(sessionLabel)"
        if let model {
            content.body = "At \(tokensFmt) tokens (\(model)). Consider /compact."
        } else {
            content.body = "At \(tokensFmt) tokens. Consider /compact."
        }
        content.categoryIdentifier = "STOP"
        let req = UNNotificationRequest(identifier: UUID().uuidString,
                                        content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func postBannerIfNeeded(_ event: NudgeEvent) {
        // Before every local gate below: a global mute, a focused source window,
        // or activate-immediately all mean "don't interrupt me at this Mac", which
        // says nothing about whether the user wants to know in Slack.
        notifySlack(for: event, isReminder: false)

        // Timed global mute swallows every interrupting output — banner,
        // sound, voice, and the activate-immediately focus jump — for all
        // events including permission prompts and welcome. The event has
        // already been appended to the store (onAppend runs before this), so
        // it still shows in the Events list; only the interruption is muted.
        // A mute an MCP client asked for spares permission prompts (see
        // PanelNav.mutes).
        if nav.mutes(event) { return }

        let config = PanelConfig.load()

        // Mascot/ripple still fire — they're driven from onAppend, not here.
        if !event.bypassMute,
           nav.isSessionMuted(event: event, in: sessions.sessions) {
            return
        }

        // tmux-hosted event: no bundleID resolves (TERM_PROGRAM=tmux). Resolve
        // the pane + focus off the main thread. Exclusive — a tmux event never
        // falls through to the bundle path below, which would raise Terminal.app
        // (notify.sh's default bundle for an unknown TERM_PROGRAM).
        if config.activateImmediately,
           event.termProgram == "tmux" || event.terminalApp == "tmux" {
            dispatchTmuxFocus(agentPID: event.agentPID, shellPID: event.shellPID, settle: false)
            return
        }
        if config.activateImmediately, let bundleID = event.bundleID {
            DispatchQueue.global(qos: .userInitiated).async {
                Self.focusHerdrPane(pids: [event.agentPID, event.shellPID])
                AppActivator.activate(bundleID: bundleID,
                                      windowTitle: event.windowTitle,
                                      ipcHook: event.ipcHook,
                                      projectPath: event.projectPath,
                                      sessionID: event.sessionID,
                                      sendApproval: false,
                                      agent: event.agent)
            }
            return
        }

        let muted = !event.bypassMute
            && config.muteWhenFocused
            && isEventSourceFocused(event)

        if muted {
            // Source window is frontmost — keep a minimal cue (chime when
            // voice is off and sound is on; nothing otherwise, matching
            // notify.sh's prior contract). No banner, no voice utterance.
            if config.soundEnabled, !config.voiceEnabled, let sound = event.soundName {
                Speaker.playSound(named: sound)
            }
            return
        }

        if config.soundEnabled, !config.voiceEnabled, let sound = event.soundName {
            Speaker.playSound(named: sound)
        }
        if config.voiceEnabled, let phrase = voicePhrase(for: event), !phrase.isEmpty {
            Speaker.speak(phrase, voice: config.voiceName, speed: config.voiceSpeed,
                          language: VoicePhrase.espeakLanguage(ofPool: event.voiceLanguage))
        }

        guard config.bannerEnabled else { return }
        postBanner(for: event)
    }

    // Speech says the session's name when it has one. The hook picks the
    // phrase but can't resolve names (they live in the app), so it sends the
    // template with its %s intact alongside the cwd-substituted string; we
    // fill in the resolved label and fall back to the hook's own version
    // when there's no name to say, or when an older installed notify.sh
    // didn't send a template at all.
    private func voicePhrase(for event: NudgeEvent) -> String? {
        VoicePhrase.spoken(template: event.voiceTemplate,
                           label: sessionLabel(for: event))
            ?? event.voiceMessage
    }

    // Returns true if the event's source editor window appears to be the
    // user's current focus. Ported from notify.sh's mute_when_focused
    // block: match the frontmost app's bundle ID first (cheap), and when
    // we have a window title to compare against, confirm via System Events.
    private func isEventSourceFocused(_ event: NudgeEvent) -> Bool {
        guard let sourceBundle = event.bundleID,
              let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              front == sourceBundle
        else { return false }

        guard let want = event.windowTitle, !want.isEmpty,
              let processName = processName(for: sourceBundle)
        else {
            // No window title to disambiguate — bundle match alone is
            // enough (single-window editors, or the user has just the one
            // project open in this app).
            return true
        }

        let script = """
        tell application "System Events"
          tell process "\(processName)"
            try
              return title of window 1
            end try
          end tell
        end tell
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
            p.waitUntilExit()
        } catch {
            return false
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let frontTitle = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return frontTitle == want
    }

    // Same bundle-ID → System Events process-name mapping as notify.sh's
    // notify_macos(); only the editors/terminals we already special-case
    // for click-to-focus need an entry here.
    private func processName(for bundleID: String) -> String? {
        switch bundleID {
        case "com.todesktop.230313mzl4w4u92": return "Cursor"
        case "com.microsoft.VSCode":          return "Code"
        case "dev.zed.Zed":                   return "Zed"
        case "com.googlecode.iterm2":         return "iTerm2"
        case "dev.warp.Warp-Stable":          return "Warp"
        case "com.mitchellh.ghostty":         return "Ghostty"
        case "com.apple.Terminal":            return "Terminal"
        default: return nil
        }
    }

    // Posts a UNNotificationRequest for an event. Used by postBannerIfNeeded
    // for the initial fire and by the snooze timer for re-fires. Request
    // identifier is a fresh UUID each time (macOS replaces by identifier);
    // event.id stays in userInfo so click handlers can find the source.
    // Chosen name when one exists, else the project folder. Was `chosenName`,
    // which is nil unless a human renamed the session — so the common case posted
    // a bare "Claude Code" with no clue which project was asking. The banner is
    // read with no surrounding context, so it takes the same label as the Events
    // row.
    private func bannerTitle(for event: NudgeEvent) -> String {
        guard let label = SessionLabel.displayName(for: event,
                                                   in: sessions.sessions,
                                                   persistence: SessionPersistence.shared,
                                                   allowTabTitle: nav.tabTitleNames)
        else { return event.title }
        return "\(event.title) — \(label)"
    }

    private func sessionLabel(for event: NudgeEvent) -> String? {
        SessionLabel.chosenName(for: event,
                                in: sessions.sessions,
                                persistence: SessionPersistence.shared,
                                allowTabTitle: nav.tabTitleNames)
    }

    // The Slack leg takes a narrower label than the on-screen ones. A tab title
    // is whatever the program in that pane wrote, and any of the common prompt
    // frameworks (oh-my-zsh, starship, most dotfiles) put "user@host:
    // /full/path" there via a precmd title hook. SlackDelivery.text already
    // treats `slackIncludeDetail` as the gate for local text on the one path
    // that leaves this machine — the tab title belongs behind that same gate,
    // otherwise someone who turned detail off on purpose gets their paths out
    // through a different door. Detail off ⇒ the DM falls back to the project
    // name, exactly as it did before this setting existed.
    private func slackSessionLabel(for event: NudgeEvent) -> String? {
        SessionLabel.chosenName(for: event,
                                in: sessions.sessions,
                                persistence: SessionPersistence.shared,
                                allowTabTitle: nav.tabTitleNames && nav.slackIncludeDetail)
    }

    // `body` overrides event.message — the reminder path reuses everything else
    // (title, category, userInfo) so a re-nudge stays actionable from the
    // banner's own Allow / Deny buttons.
    private func postBanner(for event: NudgeEvent, body: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = bannerTitle(for: event)
        content.body  = body ?? event.message
        content.categoryIdentifier = event.kind == .permission ? "PERMISSION" : "STOP"
        content.userInfo = ["eventID": event.id.uuidString]

        let center = UNUserNotificationCenter.current()
        // Agent banners clear the stack so only the live prompt shows. A feed
        // banner must not: it would wipe a permission banner's Allow/Deny. A
        // keyed feed reuses its key, so its newer banner replaces the older,
        // but only the same poster's: the source, and the extension, are in it.
        if !event.isFeed { center.removeAllDeliveredNotifications() }
        let identifier = event.isFeed
            ? (event.key.map { "\(EventStore.feedKey(event)):\($0)" } ?? UUID().uuidString)
            : UUID().uuidString
        let req = UNNotificationRequest(identifier: identifier,
                                        content: content, trigger: nil)
        center.add(req, withCompletionHandler: nil)
    }

    // MARK: - Timed global mute

    // Fires every 30s while muted: refreshes the countdown UI and lifts the
    // mute once the window passes. Nil when not muted.
    private var muteTicker: Timer?

    // Suppress all banner/sound/voice output for `minutes`, then auto-lift.
    // The state (nav.muteUntil) is transient, so a relaunch clears it. Muting
    // also dismisses any banner already on screen and cuts any in-flight voice
    // utterance, so it silences an in-flight nudge rather than only future ones.
    //
    // `sparingPrompts` is an MCP client's mute: it leaves permission prompts
    // alone, on screen and to come, so an agent can't hide what it's asking.
    func muteFor(minutes: Int, sparingPrompts: Bool = false) {
        nav.muteUntil = Date().addingTimeInterval(TimeInterval(minutes * 60))
        nav.muteSparesPrompts = sparingPrompts
        nav.muteTick += 1
        if !sparingPrompts { UNUserNotificationCenter.current().removeAllDeliveredNotifications() }
        Speaker.stopAllAudio()
        muteTicker?.invalidate()
        muteTicker = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            guard let until = self.nav.muteUntil, until > Date() else {
                self.resumeNotifications()
                return
            }
            self.nav.muteTick += 1
            self.refreshStatusBadge()
        }
        refreshStatusBadge()
    }

    func resumeNotifications() {
        muteTicker?.invalidate()
        muteTicker = nil
        nav.muteUntil = nil
        nav.muteSparesPrompts = false
        nav.muteTick += 1
        refreshStatusBadge()
    }

    // MARK: - Slack

    private let slackNotifier = SlackNotifier()

    // Adopt a token planted in the config file by a setup script or MDM, then
    // reflect what we ended up with. Runs at launch so provisioning takes effect
    // without the user touching Settings.
    private func startSlack() {
        SlackCredentials.adoptFromConfig()
        nav.slackTokenPresent = SlackCredentials.botToken() != nil
        if nav.slackTokenPresent, nav.slackMemberID == nil { detectSlackUser() }
    }

    // One clipboard read carries either half of the setup or both, so an org can
    // keep a single JSON entry in its password manager.
    private func pasteSlackSetup() {
        let pasted = NSPasteboard.general.string(forType: .string) ?? ""
        switch SlackCredentials.classify(pasted) {
        case .botToken(let token):
            storeSlack(token: token)
            nav.slackSetupNote = "Bot token stored"
            detectSlackUser()
        case .memberID(let id):
            storeSlack(memberID: id, fromEmail: false)
            nav.slackSetupNote = "Slack user set"
        case .both(let token, let id):
            storeSlack(token: token)
            storeSlack(memberID: id, fromEmail: false)
            nav.slackSetupNote = "Bot token and user stored"
        case .unrecognised:
            nav.slackSetupNote = pasted.isEmpty
                ? "Clipboard is empty"
                : "Clipboard isn't an xoxb- token or a U… member ID"
        }
    }

    private func storeSlack(token: String) {
        SlackCredentials.store(botToken: token)
        nav.slackTokenPresent = true
        nav.slackError = nil
    }

    private func storeSlack(memberID: String, fromEmail: Bool, label: String? = nil) {
        nav.slackMemberID = memberID
        nav.slackMemberLabel = label
        nav.slackIdentityFromEmail = fromEmail
        // Not a secret, and keeping it in the config lets a setup script
        // provision both halves.
        ConfigFile.write(key: SlackCredentials.configMemberKey, value: memberID)
    }

    // Suggest who to DM from the machine's git identity. Only ever a suggestion —
    // a wrong id would send prompts to a colleague — so the row shows what was
    // found and stays overridable by pasting an id.
    private func detectSlackUser() {
        guard let token = SlackCredentials.botToken() else {
            nav.slackSetupNote = "Paste a bot token first"
            return
        }
        nav.slackSetupNote = "Looking you up…"
        // ProcessOutput.read spawns a process and waits on it, so the git call
        // has to leave the main thread or the panel hitches on the keypress.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let email = SlackDirectory.gitEmail() else {
                DispatchQueue.main.async {
                    self?.nav.slackSetupNote =
                        "No git email to look up — paste your member ID"
                }
                return
            }
            SlackDirectory.lookup(token: token, email: email) { result in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch result {
                    case .found(let id, let label):
                        self.storeSlack(memberID: id, fromEmail: true, label: label)
                        self.nav.slackSetupNote =
                            "Found \(label) — send a test message to confirm"
                    case .notFound:
                        self.nav.slackSetupNote =
                            "No Slack user for \(email) — paste your member ID"
                    case .missingScope:
                        self.nav.slackSetupNote =
                            "Bot token can't look users up (needs users:read.email)"
                    case .failed(let message):
                        self.nav.slackSetupNote = "Lookup failed: \(message)"
                    }
                }
            }
        }
    }

    // The confirmation gesture: a successful test proves the token, the member id
    // and the scopes all line up, so it also turns delivery on rather than
    // leaving one more switch to remember.
    private func sendSlackTest() {
        nav.slackSetupNote = "Sending…"
        slackNotifier.send("StackNudge is connected — this is a test message.",
                           to: nav.slackMemberID) { [weak self] error in
            guard let self else { return }
            if let error {
                self.nav.slackSetupNote = "Test failed: \(error)"
                return
            }
            self.nav.slackSetupNote = "Test message sent"
            self.nav.slackError = nil
            if !self.nav.slackEnabled {
                self.nav.slackEnabled = true
                ConfigFile.write(key: "STACKNUDGE_SLACK", value: "true")
            }
        }
    }

    private func refreshSlackStatus() {
        let error = slackNotifier.lastError
        if nav.slackError != error { nav.slackError = error }
    }

    // Called from both places a nudge is decided: the first banner and a reminder.
    // Deliberately outside postBannerIfNeeded's mute/focus gates — Slack is the
    // away-from-desk channel, so it has its own rules (see SlackDelivery).
    private func notifySlack(for event: NudgeEvent, isReminder: Bool) {
        guard nav.slackTokenPresent, nav.slackMemberID != nil else { return }
        guard SlackDelivery.shouldSend(
            kind: event.kind,
            isReminder: isReminder,
            sessionMuted: nav.isSessionMuted(event: event, in: sessions.sessions),
            enabled: nav.slackEnabled,
            notifyOnStop: nav.slackNotifyOnStop,
            idleSeconds: IdleTime.seconds(),
            idleThresholdMinutes: nav.slackIdleMinutes)
        else { return }

        // Fold a burst of finished turns into one message. A reminder is exempt
        // because it is already capped per prompt, and a permission prompt is
        // exempt because it blocks an agent until answered.
        var coalesced = 0
        if event.kind == .stop, !isReminder {
            switch SlackDelivery.throttleStop(now: Date(),
                                              lastSentAt: lastStopSlackAt,
                                              suppressed: suppressedStopCount) {
            case .suppress:
                suppressedStopCount += 1
                return
            case .send(let folded):
                coalesced = folded
                lastStopSlackAt = Date()
                suppressedStopCount = 0
            }
        }

        slackNotifier.send(SlackDelivery.text(for: event,
                                              label: slackSessionLabel(for: event),
                                              includeDetail: nav.slackIncludeDetail,
                                              isReminder: isReminder,
                                              coalesced: coalesced),
                           to: nav.slackMemberID)
        // Surface a delivery failure on the Settings row. Read one tick later so
        // the in-flight request has had a chance to land; the attention ticker
        // refreshes it again on its own cadence.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.refreshSlackStatus()
        }
    }

    // MARK: - Event history

    private let eventLog = EventLog()

    // Load the durable log once at launch and attach it to the store if
    // recording is on. Loading happens regardless of the toggle: turning
    // recording off should stop new writes, not hide what's already there.
    private func startEventHistory() {
        nav.historyRecords = eventLog.load()
        store.restoreFeed(from: nav.historyRecords)
        applyEventHistorySetting()
    }

    private func applyEventHistorySetting() {
        store.log = nav.eventHistoryEnabled ? eventLog : nil
    }

    private func clearEventHistory() {
        eventLog.clear()
        nav.historyRecords = []
        nav.historyQuery = ""
    }

    // Mirror a newly-recorded event into the in-memory list so the History
    // pane updates live instead of only after the next launch. Cheap: the log
    // itself is what bounds growth, and this list is capped by the same
    // retention on the next load.
    private func noteHistory(_ event: NudgeEvent) {
        guard nav.eventHistoryEnabled else { return }
        nav.historyRecords.insert(EventRecord(at: event.timestamp,
                                              agent: event.agent,
                                              kind: event.kind.rawValue,
                                              title: event.title,
                                              message: event.message,
                                              project: event.projectPath,
                                              session: event.claudeSessionID,
                                              question: event.asksQuestion ? true : nil),
                                  at: 0)
        // Same ceiling the file gets, applied live. Without it a long-uptime
        // machine grows past the on-disk cap until relaunch, and every new
        // record refilters the whole list for the History pane.
        if nav.historyRecords.count > EventLog.maxRecords {
            nav.historyRecords.removeLast(nav.historyRecords.count - EventLog.maxRecords)
        }
    }

    // MARK: - Attention: unanswered prompts + stalled sessions

    // One entry per permission prompt still blocking its agent.
    //
    // Carries its own copy of the event rather than looking it back up in the
    // store. EventStore is a *display* cache — it prunes to maxEventsPerSession
    // per session key, and that key falls back to "agent:projectPath" for agents
    // with no claudeSessionID (Codex). Two Codex sessions in one repo therefore
    // share a key, so a second session's chatter could evict a first session's
    // still-blocking prompt and silently end its reminders while the agent stayed
    // stuck. Durable state can't hang off a cache that evicts.
    private struct PromptWatch {
        let event: NudgeEvent
        let firstSeenAt: Date
        var lastNudgedAt: Date
        var remindersSent: Int
    }
    private var promptWatches: [NudgeEvent.ID: PromptWatch] = [:]
    private var attentionTicker: Timer?

    // Rate limiting for "finished a turn" DMs — see SlackDelivery.throttleStop.
    // Reset whenever the user is back at the machine, so the first stop of each
    // absence arrives promptly instead of being swallowed by a cooldown left
    // running from the previous one.
    private var lastStopSlackAt: Date?
    private var suppressedStopCount = 0
    // When the current run of "user is at the machine" began — see
    // SlackDelivery.presenceEffect for why the duration is what matters.
    private var presentSince: Date?

    // 5s so the menu-bar count clears promptly after an approval. Nothing
    // explicitly deregisters a watch — see reconcilePromptWatches — so the tick
    // is also what notices a prompt was answered, and a slower cadence would
    // leave a stale count on screen.
    private func startAttentionTicking() {
        attentionTicker?.invalidate()
        attentionTicker = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            self?.tickAttention()
        }
    }

    private func tickAttention() {
        let now = Date()
        reconcilePromptWatches(now: now)
        if nav.pendingPromptCount != promptWatches.count {
            nav.pendingPromptCount = promptWatches.count
            refreshStatusBadge()
        }
        remindOnOldestDuePrompt(now: now)
        refreshStalledSessions(now: now)
        applyPresenceToStopThrottle(now: now)
        if nav.slackTokenPresent { refreshSlackStatus() }
        extensions.tick(visibleTab: visibleExtensionTab)
    }

    // The extension whose tab is both open and actually on screen. nil when the
    // panel is hidden, so a `whileFocusedOnly` extension stops polling the moment
    // the panel goes away rather than when the tab changes.
    //
    // isVisible alone isn't enough: hiding in compact mode collapses to the pill
    // and returns before orderOut, and applyCompactLayout then orderFronts the
    // same window. So the window is visible, nav.mode is still the extension tab,
    // and PanelContentView is rendering CompactView instead of it — the exact
    // case this guard exists to exclude.
    private var visibleExtensionTab: String? {
        guard panel?.isVisible == true,
              !(nav.compactMode && !nav.compactExpanded),
              case .extensionTab(let id) = nav.mode
        else { return nil }
        return id
    }

    // Clear the finished-turn cooldown while the user is actually at the machine,
    // so the first stop after they walk away is sent immediately rather than
    // being swallowed by a window left over from the previous absence. With the
    // idle gate set to Always there is no "present" to detect, so the cooldown
    // runs continuously — which is what that setting asks for.
    private func applyPresenceToStopThrottle(now: Date) {
        let presentFor = presentSince.map { now.timeIntervalSince($0) } ?? 0
        switch SlackDelivery.presenceEffect(idleSeconds: IdleTime.seconds(),
                                            idleThresholdMinutes: nav.slackIdleMinutes,
                                            presentFor: presentFor) {
        case .away:
            presentSince = nil
        case .brieflyPresent:
            // Could be one stray HID event, so the cooldown restarts but
            // anything not yet reported is kept for the next message.
            if presentSince == nil { presentSince = now }
            lastStopSlackAt = nil
        case .sustainedPresent:
            // Long enough to have been a person, so what they missed is no
            // longer news — the panel has had it in front of them all along.
            lastStopSlackAt = nil
            suppressedStopCount = 0
        }
    }

    // A permission prompt we can *prove* is still blocking.
    //
    // The file existing is necessary but not sufficient, which is what this used
    // to claim. notify.sh removes the FIFO from a trap on EXIT, and nothing runs
    // that for SIGKILL — which is what the agent does to the hook when the user
    // answers in its own UI — so the file routinely outlives the process. The
    // hook's liveness is the other half: see AttentionPolicy.isAnswerable.
    //
    // Observability-only agents (Gemini, Antigravity) get no FIFO because their
    // hooks can't consume a decision, so they're never reminded about. A
    // reminder we can't verify would eventually fire for prompts already
    // handled in the terminal, and a nudge that cries wolf is worse than none.
    private func isBlockingPrompt(_ event: NudgeEvent) -> Bool { event.isStillBlocking }

    // Register newly-arrived prompts and drop answered ones. Deliberately
    // reconciled from observable state rather than hooked into each resolution
    // path: every allow/deny route already removes the event or lets the hook
    // exit, so no future code path can forget to deregister here.
    private func reconcilePromptWatches(now: Date) {
        for event in store.events where isBlockingPrompt(event) {
            if promptWatches[event.id] == nil {
                promptWatches[event.id] = PromptWatch(event: event,
                                                      firstSeenAt: event.timestamp,
                                                      lastNudgedAt: now,
                                                      remindersSent: 0)
            }
        }
        // Retire on the FIFO *and* its hook's liveness, never on store
        // membership — see PromptWatch.
        // The age cap is the backstop for a hook killed hard enough to skip its
        // cleanup trap: past its own timeout the prompt can't be answered from
        // the panel anyway, so a leaked FIFO must not pin the count on forever.
        promptWatches = promptWatches.filter { _, watch in
            isBlockingPrompt(watch.event)
                && now.timeIntervalSince(watch.firstSeenAt) < AttentionPolicy.promptLifetime
        }
    }

    // Re-nudge one prompt per tick — the oldest that's due. postBanner clears
    // delivered notifications first, so firing several at once would leave only
    // the last on screen and burn the others' reminder budget for nothing. At a
    // 5s tick a queue still drains promptly.
    private func remindOnOldestDuePrompt(now: Date) {
        guard nav.remindMinutes > 0, !promptWatches.isEmpty else { return }
        // Deliberately not gated on nav.isMuted: mute means "stop interrupting
        // me *here*", and Slack exists because the user is elsewhere — the same
        // rule postBannerIfNeeded already applies to the first nudge. Gating the
        // reminder too made the two inconsistent: muted users got the opening
        // Slack DM and then silence. Local cues are still gated, below.
        // Reminders are all for prompts, which an MCP client's mute spares.
        let localEligible = !nav.isMuted || nav.muteSparesPrompts
        let slackEligible = nav.slackEnabled && nav.slackTokenPresent && nav.slackMemberID != nil
        // Nothing can be delivered, so don't spend a reminder from the budget —
        // the prompt should still get its nudges once the mute lifts.
        guard localEligible || slackEligible else { return }

        let due = promptWatches.values
            .filter { watch in
                AttentionPolicy.shouldRemind(now: now,
                                             firstSeenAt: watch.firstSeenAt,
                                             lastNudgedAt: watch.lastNudgedAt,
                                             remindersSent: watch.remindersSent,
                                             intervalMinutes: nav.remindMinutes)
            }
            // A per-session mute silences its prompts too, matching the
            // first-banner gate in postBannerIfNeeded.
            .filter { !nav.isSessionMuted(event: $0.event, in: sessions.sessions) }

        guard let watch = due.min(by: { $0.firstSeenAt < $1.firstSeenAt }) else { return }
        let event = watch.event

        let config = PanelConfig.load()
        promptWatches[event.id]?.lastNudgedAt = now
        promptWatches[event.id]?.remindersSent += 1

        notifySlack(for: event, isReminder: true)

        guard localEligible else { return }
        if config.bannerEnabled {
            postBanner(for: event,
                       body: AttentionPolicy.reminderBody(original: event.message,
                                                          waitedSince: watch.firstSeenAt,
                                                          now: now))
        }
        // Same contract as a first nudge: voice replaces the chime when it's on.
        if config.voiceEnabled {
            let label = sessionLabel(for: event) ?? event.agent
            Speaker.speak("Still waiting on \(label)",
                          voice: config.voiceName, speed: config.voiceSpeed)
        } else if config.soundEnabled, let sound = event.soundName {
            Speaker.playSound(named: sound)
        }
    }

    // Sessions the agent still reports as busy that have produced nothing for
    // the configured window — usually a wedged tool call. Flagged in the
    // Sessions tab only; no banner, because unlike a permission prompt there's
    // no action to take and a stall often resolves itself.
    private func refreshStalledSessions(now: Date) {
        guard nav.stalledMinutes > 0 else {
            if !nav.stalledSessionKeys.isEmpty { nav.stalledSessionKeys = [] }
            return
        }
        let stalled = Set(sessions.sessions.compactMap { session -> String? in
            guard AttentionPolicy.isStalled(lastActivityAt: session.lastActivityAt,
                                            busy: session.liveStatus == "busy",
                                            now: now,
                                            thresholdMinutes: nav.stalledMinutes)
            else { return nil }
            return SessionPersistence.key(for: session)
        })
        // Newly stalled only: one event per stall, not one per tick.
        let newlyStalled = stalled.subtracting(nav.stalledSessionKeys)
        for session in sessions.sessions {
            guard let key = SessionPersistence.key(for: session), newlyStalled.contains(key) else { continue }
            mcpServer?.emit("session.stalled", data: MCPAppEvents.stalled(session, quietMinutes: nav.stalledMinutes))
        }
        if stalled != nav.stalledSessionKeys { nav.stalledSessionKeys = stalled }
    }

    // Single owner of the status item's appearance: the mute countdown wins the
    // icon when muted, and the pending-prompt count and any extension badges
    // ride alongside either way.
    private func refreshStatusBadge() {
        menuBar?.refreshStatusBadge(muteUntil: nav.muteUntil,
                                    pendingPrompts: nav.pendingPromptCount,
                                    glances: nav.menuBarGlances,
                                    nameGlances: nav.namesMenuBarGlances)
    }

    // Snooze: mark the event, schedule a Timer to clear the snooze flag and
    // re-post a fresh banner after `seconds`. The hook stays blocked on the
    // FIFO the whole time. If the event is removed (resolved or dismissed)
    // before the timer fires, the timer becomes a no-op via the lookup.
    private func snoozeEvent(_ event: NudgeEvent, for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        store.setSnoozedUntil(id: event.id, until)
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()

        Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self,
                  let current = self.store.events.first(where: { $0.id == event.id })
            else { return }
            self.store.setSnoozedUntil(id: current.id, nil)
            // Respect an active global mute. The snooze re-fire posts a banner
            // directly, bypassing postBannerIfNeeded's mute gate, so guard it
            // here too. The snooze flag is already cleared, so the event stays
            // visible in the panel — only the banner interruption is dropped.
            guard !self.nav.mutes(current) else { return }
            self.postBanner(for: current.with(snoozedUntil: nil))
        }
    }

    // Called when the user clicks the banner or its action button.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }
        // Veto the deferred panel-show that applicationShouldHandleReopen
        // queued: we know this activation came from a banner click, not
        // a user re-opening the app.
        bannerActivationUntil = Date().addingTimeInterval(0.5)
        guard let eventID = response.notification.request.content.userInfo["eventID"] as? String,
              let event = store.events.first(where: { $0.id.uuidString == eventID })
        else { return }

        // Snooze: don't write the FIFO, don't remove the event. Just mark
        // it as snoozed and schedule a re-fire of the banner after the
        // chosen duration. The hook stays blocked the whole time.
        switch response.actionIdentifier {
        case "SNOOZE_5M":
            snoozeEvent(event, for: 5 * 60)
            return
        case "SNOOZE_15M":
            snoozeEvent(event, for: 15 * 60)
            return
        default:
            break
        }

        // Resolve a blocking permission's FIFO from the chosen action so the
        // agent never hangs to its 550s timeout. Only a body tap goes on to
        // focus the editor.
        // A feed has no window to raise; its banner opens its link and leaves
        // the event listed, read.
        if event.isFeed {
            store.setRead(id: event.id, true)
            if let url = event.url { NSWorkspace.shared.open(url) }
            return
        }
        store.remove(id: event.id)
        if let fifo = event.fifoPath {
            let reply = Self.bannerReply(to: response.actionIdentifier)
            DispatchQueue.global(qos: .userInitiated).async { Self.writeFIFO(fifo, reply) }
            guard reply == .release else { return }
        }

        let approve = response.actionIdentifier == "ALLOW"

        // tmux-hosted event: focus the pane via the tmux server (no bundleID
        // resolves under tmux). The permission decision rides the FIFO, not a
        // keystroke, so `approve` doesn't apply here. Exclusive — return even if
        // the pane can't be resolved, so we never fall through and raise Terminal.app.
        if event.termProgram == "tmux" || event.terminalApp == "tmux" {
            NSApp.hide(nil)
            dispatchTmuxFocus(agentPID: event.agentPID, shellPID: event.shellPID, settle: true)
            return
        }
        guard let bundleID = event.bundleID else { return }

        // Hide the app first so the system restores focus to the previous
        // frontmost app before AppActivator tries to raise the target window.
        // Without this the brief activation of stack-nudge interferes with
        // window detection in AppActivator.
        NSApp.hide(nil)

        DispatchQueue.global(qos: .userInitiated).async {
            Thread.sleep(forTimeInterval: 0.15)
            Self.focusHerdrPane(pids: [event.agentPID, event.shellPID])
            AppActivator.activate(bundleID: bundleID,
                                  windowTitle: event.windowTitle,
                                  ipcHook: event.ipcHook,
                                  projectPath: event.projectPath,
                                  sessionID: event.sessionID,
                                  sendApproval: approve,
                                  agent: event.agent)
        }
    }

    // A swipe-away denies, so the hook doesn't sit out its 550s with the banner
    // gone. A body tap means "take me there": the hook lets go and the agent's
    // own prompt takes over. Codex draws that prompt only once its hook returns,
    // so holding on left its terminal with nothing to answer.
    static func bannerReply(to actionIdentifier: String) -> PromptReply {
        switch actionIdentifier {
        case "ALLOW": return .allow
        case "DENY", UNNotificationDismissActionIdentifier: return .deny
        default: return .release
        }
    }

    // Write a reply to the hook's FIFO. The source notify.sh
    // is blocked on `select`, so this returns immediately after writing.
    private static func writeFIFO(_ path: String, _ reply: PromptReply) {
        let fd = Darwin.open(path, O_WRONLY | O_NONBLOCK)
        guard fd >= 0 else { return }
        defer { Darwin.close(fd) }
        let line = reply.rawValue + "\n"
        _ = line.withCString { Darwin.write(fd, $0, strlen($0)) }
    }

    // Show banners even when the app is frontmost (needed for accessory apps).
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner])
    }

    @discardableResult
    private func registerHotkey(spec: String) -> Bool {
        let new = Hotkey(spec: spec) { [weak self] in self?.toggle() }
        guard let new else {
            FileHandle.standardError.write(Data(
                "stack-nudge-panel: failed to register hotkey '\(spec)'\n".utf8))
            return false
        }
        hotkey = new  // releasing the old instance unregisters it via deinit
        return true
    }

    private func registerSpeakHotkey(spec: String) -> Bool {
        let new = Hotkey(spec: spec, id: 2) { SpeakSelection.trigger() }
        guard let new else {
            FileHandle.standardError.write(Data(
                "stack-nudge-panel: failed to register speak hotkey '\(spec)'\n".utf8))
            return false
        }
        speakHotkey = new  // releasing the old instance unregisters it via deinit
        return true
    }


    // MARK: - Config file watcher

    private var configWatcher: DispatchSourceFileSystemObject?

    // Watches ~/.stack-nudge/config for writes so that edits made via "Open
    // config file…" or any external editor flow back into the running panel
    // without needing a daemon restart. Most macOS editors save by writing to
    // a temp file and renaming, which would orphan a vanilla file watcher; we
    // re-arm on .rename/.delete so subsequent edits keep firing.
    private func startConfigWatcher() {
        configWatcher?.cancel()
        configWatcher = nil

        let fd = open(ConfigFile.path, O_EVTONLY)
        guard fd >= 0 else {
            // File may not exist yet during install — try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.startConfigWatcher()
            }
            return
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            self.reloadConfigFromDisk()
            if flags.contains(.rename) || flags.contains(.delete) {
                // Atomic-save replaced the inode under us; re-open against
                // the new file. Small delay lets the editor finish its swap.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.startConfigWatcher()
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        configWatcher = source
    }

    private func reloadConfigFromDisk() {
        let config = PanelConfig.load()
        if config.hotkeySpec != nav.hotkeyDisplay {
            if registerHotkey(spec: config.hotkeySpec) {
                nav.hotkeyDisplay = config.hotkeySpec
            }
        }
    }

    // Opened from Settings, the menu bar and the setup screen. ← goes back to
    // setup when that's where it came from, and to Settings from anywhere else.
    func showPermissions() {
        if nav.mode != .permissions {
            nav.permissionsReturnMode = nav.mode == .bootstrap ? .bootstrap : .settings
            permissions.selected = .notifications
        }
        nav.mode = .permissions
        // Also when visible but not key: a pinned panel the user clicked away
        // from would show the page without taking its keys.
        if !panel.isKeyWindow || (nav.compactMode && !nav.compactExpanded) { showPanel() }
    }

    // Fired when the user re-opens the app while it's already running —
    // double-click from Finder, `open -a StackNudge`, Spotlight — AND
    // (less obviously) as part of the system activation sequence that
    // accompanies a notification-banner click. In the banner-click case
    // this delegate fires BEFORE userNotificationCenter(_:didReceive:),
    // so calling showPanel() here flashes the panel up just before
    // didReceive's NSApp.hide() takes it back down.
    //
    // Defer the show so didReceive can veto. If a banner-click delegate
    // arrives within the window, it bumps bannerActivationUntil and we
    // skip. For a true app-icon reopen, no banner delegate fires and
    // the panel appears after the brief delay.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            // Compact mode: the pill is the resting state and is always
            // visible. Unsolicited reopen events (Dock click, Spotlight,
            // AppleEvent activations from other apps, banner side-effects
            // not caught by the bannerActivationUntil veto) used to expand
            // the pill into the full panel — surfacing as "panel randomly
            // appears for a few seconds before collapsing." Keep the pill
            // at rest; just raise it in case another full-screen app
            // covered it.
            if self.nav.compactMode, !self.nav.compactExpanded {
                self.panel.orderFront(nil)
                return
            }
            if Date() < self.bannerActivationUntil { return }
            // Suppress if a banner just posted — macOS sometimes routes a
            // reopen through us as a side effect of the notification arriving,
            // and the user did not actually ask for the panel.
            if Date().timeIntervalSince(self.lastEventArrivalAt) < 2 { return }
            self.showPanel()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        listener?.stop()
        mcpServer?.stop()
        quotaTimer?.invalidate()
        quotaTimer = nil
        // Stop any in-flight afplay/stackvox children so Quit silences
        // audio that was triggered by us — the original bug that motivated
        // moving the bell from notify.sh into the app.
        Speaker.stopAllAudio()
        // Service extensions run until told otherwise, so they are told, and
        // the quit waits for them rather than leaving them running unowned.
        extensions.stopServices()
    }

    // MARK: - PanelKeyDelegate

    // A function, not an inline check, so widening the set is a visible edit.
    // Nine is the ceiling: orderedTabs beyond this are reachable by ←/→ only.
    static let tabDigits: [UInt16] = [
        KeyCode.one, KeyCode.two, KeyCode.three, KeyCode.four, KeyCode.five,
        KeyCode.six, KeyCode.seven, KeyCode.eight, KeyCode.nine,
    ]

    static func eventsOwnsKeyboard(_ mode: PanelMode) -> Bool { mode == .events }

    // The keys that mean one thing on every page (see AGENTS.md, Keyboard
    // navigation): Esc cancels a text field or, outside one, hides the panel,
    // ⌘←/→ step through the tabs, ⌘, opens Settings, and ⌫ in an empty text
    // field cancels it too.
    func panelHandlesGlobalKey(_ event: NSEvent, fieldEditor: NSTextView?) -> Bool {
        let recording = nav.recordingHotkey || nav.recordingSpeakHotkey
        switch globalKeys.route(event, recording: recording, fieldEditor: fieldEditor) {
        case .swallowRepeat:
            return true
        case .hide:
            hidePanel()
        case .stepTab(let delta):
            // Setup opened this page and has no tab strip to step along.
            if nav.mode == .permissions, nav.permissionsReturnMode == .bootstrap { return false }
            guard let target = Self.stepTabTarget(from: nav.mode, by: delta, in: nav.orderedTabs)
            else { return false }
            if target != nav.mode { nav.mode = target }
        case .openSettings:
            guard Self.canOpenSettings(mode: nav.mode,
                                       permissionsReturnMode: nav.permissionsReturnMode,
                                       orderedTabs: nav.orderedTabs)
            else { return false }
            nav.mode = .settings
        case .cancelField:
            cancelField()
        case nil:
            return false
        }
        return true
    }

    // The keys panelHandlesGlobalKey owns, plus the one thing they remember:
    // which key is still held from a press that ended something. Held so the
    // decisions and the state they leave behind are tested together, not just
    // the tables underneath.
    struct GlobalKeyRouter {
        private(set) var swallowingRepeatsOf: UInt16?

        mutating func route(_ event: NSEvent, recording: Bool,
                            fieldEditor: NSTextView?) -> GlobalKeyAction? {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            // The ⌫ or Esc that cancelled a field, or the combo a recording just
            // took, may still be held. Once the field or the recording lets go,
            // a repeat would reach the page: Esc would hide the panel, ⌫ would
            // reach the page's own ⌫. So they're swallowed until a fresh press.
            let gate = PanelController.repeatGate(keyCode: event.keyCode, isRepeat: event.isARepeat,
                                                  armed: swallowingRepeatsOf)
            swallowingRepeatsOf = gate.armed
            if gate.swallow { return .swallowRepeat }
            let action = PanelController.globalKeyAction(keyCode: event.keyCode, modifiers: modifiers,
                                                         recording: recording,
                                                         inEmptyField: fieldEditor?.string.isEmpty,
                                                         isRepeat: event.isARepeat)
            // An input method composing text owns Esc and ⌫ until it commits.
            // ⌘←/→ still switch tabs.
            if fieldEditor?.hasMarkedText() == true, action != nil {
                if case .stepTab = action {} else { return nil }
            }
            // A combo the recorder is about to take ends the recording, after
            // which a held ⌘Esc would read as Esc and hide the panel.
            let recorderTakesIt = recording && action == nil && !modifiers.isEmpty
            if action == .cancelField || recorderTakesIt { swallowingRepeatsOf = event.keyCode }
            return action
        }

        // For a key that ends a screen: a held ⏎ would otherwise repeat into
        // whatever page comes next.
        mutating func swallowRepeats(of keyCode: UInt16) {
            swallowingRepeatsOf = keyCode
        }
    }

    // Whether to swallow a key held over from a cancel or a recording, and
    // what stays armed. Only a repeat of the very key that armed it is eaten;
    // any fresh press, of that key or another, disarms.
    static func repeatGate(keyCode: UInt16, isRepeat: Bool,
                           armed: UInt16?) -> (swallow: Bool, armed: UInt16?) {
        guard isRepeat else { return (false, nil) }
        return (keyCode == armed, armed)
    }

    enum DestructiveKeyAction: Equatable {
        case act
        case ignoreRepeat
    }

    // Killing a session, removing a phrase or an extension: ⌘⌫ or ⌘⌦, never a bare ⌫ (also
    // the key that empties and cancels a text field, so one press too many
    // would act) and never a repeat (the selection moves on after each, so a
    // held key would take out the next one too). nil for every other key.
    static func destructiveKeyAction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
                                     isRepeat: Bool) -> DestructiveKeyAction? {
        guard modifiers == .command,
              keyCode == KeyCode.delete || keyCode == KeyCode.forwardDelete
        else { return nil }
        return isRepeat ? .ignoreRepeat : .act
    }

    // What the pages call, so the modifier masking and the repeat flag can't be
    // got wrong at each call site. ⌦ arrives with .function set, caps lock
    // with .capsLock; neither counts.
    static func destructiveKeyAction(for event: NSEvent) -> DestructiveKeyAction? {
        destructiveKeyAction(keyCode: event.keyCode,
                             modifiers: event.modifierFlags.intersection([.command, .control, .option, .shift]),
                             isRepeat: event.isARepeat)
    }

    enum ClearConfirmKeyAction: Equatable {
        case clear
        case cancel
        case ignoreRepeat
    }

    // The key that answers "Clear all?". A held C autorepeats, and its first
    // repeat lands here about half a second after the press that asked, so a
    // repeat answers nothing and the question stays up (AGENTS.md: destructive
    // keys ignore autorepeat). A fresh C clears; any other key backs out.
    static func clearConfirmKeyAction(keyCode: UInt16, shifted: Bool, isRepeat: Bool) -> ClearConfirmKeyAction {
        if isRepeat { return .ignoreRepeat }
        return keyCode == KeyCode.cKey && !shifted ? .clear : .cancel
    }

    enum SessionLaunchKeyAction: Equatable {
        case resume
        case newSession
        case ignoreRepeat
    }

    // O and T on the Sessions page. Plain keys only, so ⌘T and friends stay with
    // the app, and autorepeat is swallowed because each press reads transcripts
    // off disk and then opens a menu.
    static func sessionLaunchKeyAction(for event: NSEvent) -> SessionLaunchKeyAction? {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty else { return nil }
        switch event.keyCode {
        case KeyCode.oKey: return event.isARepeat ? .ignoreRepeat : .resume
        case KeyCode.tKey: return event.isARepeat ? .ignoreRepeat : .newSession
        default:           return nil
        }
    }

    // The tab ⌘←/→ lands on. A sub-page steps from the tab it belongs to, so
    // ⌘← on Phrases goes to the tab before Settings. The mode itself comes
    // back at either end of the strip, so the key is still used up there; nil
    // where there is no strip to step along (setup, update and the like).
    static func stepTabTarget(from mode: PanelMode, by delta: Int,
                              in tabs: [PanelMode]) -> PanelMode? {
        guard let anchor = PanelContentView.tabStripAnchor(for: mode, in: tabs),
              let index = tabs.firstIndex(of: anchor)
        else { return nil }
        return tabs.indices.contains(index + delta) ? tabs[index + delta] : mode
    }

    // Where ⌘, and the menu's Settings… may take over the screen. Same rule as
    // ⌘←/→: setup, the update screens and Permissions opened from setup have
    // no tab strip, and leaving them would strand setup until a relaunch.
    static func canOpenSettings(mode: PanelMode, permissionsReturnMode: PanelMode,
                                orderedTabs: [PanelMode]) -> Bool {
        if mode == .permissions, permissionsReturnMode == .bootstrap { return false }
        return stepTabTarget(from: mode, by: 0, in: orderedTabs) != nil
    }

    enum GlobalKeyAction: Equatable {
        // A repeat of a key that already ended something; see GlobalKeyRouter.
        case swallowRepeat
        case hide
        case stepTab(Int)
        case openSettings
        case cancelField
    }

    // Pure so the table is testable. `inEmptyField` is nil when no text field
    // has focus. While recording a hotkey, ⌘←/→ go to the recorder like any
    // other combo. It can't bind an arrow, so they do nothing there; stepping
    // tab instead would leave the recording running on a page you can't see.
    // ⌫ cancels only on a fresh press: holding it to clear a field stops at
    // empty rather than running on out of the field.
    static func globalKeyAction(keyCode: UInt16,
                                modifiers: NSEvent.ModifierFlags,
                                recording: Bool,
                                inEmptyField: Bool?,
                                isRepeat: Bool = false) -> GlobalKeyAction? {
        switch keyCode {
        // A recording takes Esc with a modifier as the combo itself.
        case KeyCode.escape where !(recording && !modifiers.isEmpty):
            return inEmptyField == nil && !recording ? .hide : .cancelField
        case KeyCode.leftArrow where modifiers == .command && !recording:
            return .stepTab(-1)
        case KeyCode.rightArrow where modifiers == .command && !recording:
            return .stepTab(1)
        case KeyCode.comma where modifiers == .command && !recording && !isRepeat:
            return .openSettings
        case KeyCode.delete where modifiers.isEmpty && inEmptyField == true && !isRepeat:
            return .cancelField
        default:
            return nil
        }
    }

    // Esc in a text field, or ⌫ in one that's already empty: put the field back
    // the way it was and give the keyboard back to the page. A search, filter or
    // new-phrase field empties; the rename keeps the old name, a config field
    // its saved value. Focus goes first, because a field writes its text back
    // through its binding as it ends editing, and that would undo the revert.
    // A shortcut being recorded is cancelled the same way, keeping the old one.
    private func cancelField() {
        if nav.recordingSpeakHotkey { nav.cancelRecordingSpeakHotkey() }
        if nav.recordingHotkey { nav.cancelRecordingHotkey() }
        panel.makeFirstResponder(nil)
        switch Self.fieldToCancel(in: nav.mode, renaming: sessions.renamingPID != nil) {
        case .historyQuery:   nav.historyQuery = ""
        case .rename:         sessions.cancelRename()
        case .catalogueQuery: extensionCatalog.query = ""
        case .sourceDraft:    extensionSources.draft = ""
        case .extensionValue: nav.cancelExtensionTextEdit()
        case .phraseDraft:    phrases.draft = ""
        case nil:             break
        }
    }

    // Which field a page's cancel puts back, as a value so a test can see
    // every page's answer. Settings' is the text row being typed into on an
    // extension's page, which goes back to its saved value.
    enum FieldToCancel: Equatable {
        case historyQuery, rename, catalogueQuery, extensionValue, phraseDraft, sourceDraft
    }

    static func fieldToCancel(in mode: PanelMode, renaming: Bool) -> FieldToCancel? {
        switch mode {
        case .events:               return .historyQuery
        case .sessions where renaming: return .rename
        case .extensions:           return .catalogueQuery
        case .settings:             return .extensionValue
        case .phrases:              return .phraseDraft
        case .extensionSources:     return .sourceDraft
        default:                    return nil
        }
    }

    func panelHandlesKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags
        let blockingMods: NSEvent.ModifierFlags = [.control, .option]
        let cmdOnly = mods.intersection([.command, .control, .option, .shift]) == .command

        // From the pill (compact-not-expanded), M expands to full panel.
        // Mirrors the M-to-collapse shortcut shown in the full panel's
        // footer. Gated on compactMode so the shortcut quietly no-ops
        // when the user has turned off the widget.
        if nav.compactMode, !nav.compactExpanded,
           event.keyCode == KeyCode.mKey,
           mods.intersection([.command, .control, .option, .shift]).isEmpty {
            expandFromCompact()
            return true
        }

        // While recording a hotkey, capture the next combo. Arrow keys / Tab
        // bail out gracefully — otherwise users who entered record mode by
        // mistake would be stuck on row 0 with all their keypresses swallowed.
        // A bare Esc never reaches here: panelHandlesGlobalKey cancels the
        // recording, as it cancels a text field. Esc with a modifier does, to
        // be recorded.
        if nav.recordingHotkey || nav.recordingSpeakHotkey {
            let recordingSpeak = nav.recordingSpeakHotkey
            let plainNav = mods.intersection([.command, .control, .option, .shift]).isEmpty
            if plainNav {
                switch event.keyCode {
                case KeyCode.upArrow:
                    if recordingSpeak { nav.cancelRecordingSpeakHotkey() } else { nav.cancelRecordingHotkey() }
                    nav.selectPrevRow()
                    return true
                case KeyCode.downArrow, KeyCode.tab:
                    if recordingSpeak { nav.cancelRecordingSpeakHotkey() } else { nav.cancelRecordingHotkey() }
                    nav.selectNextRow()
                    return true
                default:
                    break
                }
            }
            let captured = mods.intersection([.command, .control, .option, .shift])
            // Need at least one modifier — Carbon RegisterEventHotKey rejects
            // bare keys, and we don't want to bind plain "n" by accident.
            guard !captured.isEmpty else { return true }
            if let spec = Hotkey.encode(eventModifiers: mods.rawValue, keyCode: event.keyCode) {
                if recordingSpeak { nav.commitSpeakHotkey(spec) } else { nav.commitHotkey(spec) }
            }
            return true
        }

        // Cmd+1…9 jump directly between modes; the in-panel tab strip is
        // the discoverable mouse equivalent. Cmd+←/→ steps through the same
        // ordered tab list in panelHandlesGlobalKey, so it works from a text
        // field too.
        if cmdOnly {
            switch event.keyCode {
            case KeyCode.one, KeyCode.two, KeyCode.three, KeyCode.four,
                 KeyCode.five, KeyCode.six, KeyCode.seven, KeyCode.eight, KeyCode.nine:
                guard let digit = Self.tabDigits.firstIndex(of: event.keyCode),
                      nav.orderedTabs.indices.contains(digit) else { return false }
                nav.mode = nav.orderedTabs[digit]
                return true
            case KeyCode.upArrow, KeyCode.downArrow:
                // Cmd+↑/↓ jump the current page to its first / last item (the
                // scroll follows selection). Returns false for screens with
                // nothing to jump, so the key passes through untouched.
                return jumpToEdge(top: event.keyCode == KeyCode.upArrow)
            default:
                break
            }
        }

        // Bootstrap experience (Esc hides, as everywhere):
        //   .idle:       Enter → install
        //   .installing: Enter no-op (install is running)
        //   .done:       Enter → continue to events
        //   .failed:     Enter no-op
        if nav.mode == .bootstrap {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            switch event.keyCode {
            case KeyCode.returnKey, KeyCode.numpadEnter:
                switch nav.bootstrapPhase {
                case .idle:
                    nav.actions?.runBootstrap()
                case .done:
                    nav.mode = .events
                case .installing, .failed:
                    break
                }
                return true
            default:
                return true  // swallow other keys; wizard is single-purpose
            }
        }

        // Uninstall flow: Enter confirms (when on the confirm step),
        // ← cancels back to settings (only when not mid-run).
        if nav.mode == .uninstall {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            switch event.keyCode {
            case KeyCode.leftArrow:
                if nav.uninstallPhase == .confirm {
                    nav.mode = .settings
                }
                return true
            case KeyCode.returnKey, KeyCode.numpadEnter:
                if nav.uninstallPhase == .confirm {
                    nav.actions?.runUninstall()
                }
                return true
            default:
                return true
            }
        }

        // Post-update view: see postUpdateKeyAction. Single-purpose screen, no
        // other navigation allowed while it's up.
        if nav.mode == .postUpdate {
            let flags = mods.intersection([.command, .control, .option, .shift])
            switch Self.postUpdateKeyAction(keyCode: event.keyCode, modifiers: flags,
                                            focus: nav.postUpdateFocus,
                                            offerShowing: nav.showCompanionOffer) {
            case .moveFocus(let focus): nav.postUpdateFocus = focus
            case .turnOn:
                globalKeys.swallowRepeats(of: event.keyCode)
                nav.acceptCompanionOffer()
            case .dismiss:
                globalKeys.swallowRepeats(of: event.keyCode)
                nav.dismissPostUpdate()
            case .swallow:              break
            }
            return true
        }

        // Update-confirm: Enter triggers install, ← cancels back to Settings.
        if nav.mode == .updateConfirm {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            switch event.keyCode {
            case KeyCode.leftArrow:
                nav.mode = .settings
                return true
            case KeyCode.returnKey, KeyCode.numpadEnter:
                nav.actions?.runUpdate()
                return true
            default:
                return false
            }
        }

        // Updating: ← back to Settings, and only after a failure (so the user
        // can't accidentally abandon a live install).
        if nav.mode == .updating {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            switch event.keyCode {
            case KeyCode.leftArrow where nav.updaterPhase == .failed:
                nav.mode = .settings
                return true
            default:
                return false
            }
        }

        // Sessions mode: ↑/↓ select, Enter focus, ⌘⌫ kill, N rename, O resume, T new.
        // While the rename TextField is active, every key flows through to
        // SwiftUI; the field handles Enter via .onSubmit, and ⌫ on an empty
        // name cancels (panelHandlesGlobalKey).
        if nav.mode == .sessions {
            if sessions.renamingPID != nil { return false }
            let flags = mods.intersection([.command, .control, .option, .shift])
            // Kill: see destructiveKeyAction. No confirmation, so never R.
            switch Self.destructiveKeyAction(for: event) {
            case .act:          killSelectedSession(); return true
            case .ignoreRepeat: return true
            case nil:           break
            }
            switch Self.sessionLaunchKeyAction(for: event) {
            case .resume:       showResumeMenu(); return true
            case .newSession:   showNewSessionMenu(); return true
            case .ignoreRepeat: return true
            case nil:           break
            }
            let plain = flags.isEmpty
            switch event.keyCode {
            case KeyCode.upArrow where plain:
                selectPrevSession()
            case KeyCode.downArrow where plain:
                selectNextSession()
            case KeyCode.returnKey, KeyCode.numpadEnter:
                guard plain else { return false }
                focusSelectedSession()
            case KeyCode.nKey:
                // Accept N regardless of shift (same physical key for n / N).
                guard mods.intersection([.command, .control, .option]).isEmpty else { return false }
                let pid = sessions.selectedPID ?? sessions.sessions.first?.pid
                if let pid { sessions.startRenaming(pid) }
            case KeyCode.mKey where plain:
                toggleMuteSelectedSession()
            default:
                return false
            }
            return true
        }

        // Extensions browser. The page opens with its search field unfocused, so
        // this branch owns the keyboard: ← steps back, / hands over to the
        // field, and any printable character seeds the query and hands over —
        // so type-to-search costs no extra keystroke despite the field not
        // grabbing focus. Once the field *is* first responder it consumes keys
        // before NSWindow.keyDown: its own .onSubmit hands the list back, and
        // ⌫ on an empty query does the same.
        //
        // Exactly the history pane's contract, and for the same reason. The
        // first attempt at this focused the field on arrival and changed the
        // default branch to `return false` so letters could "reach SwiftUI" —
        // which had it backwards. A focused field already takes every key before
        // this function runs, so nothing needed releasing; all that changed was
        // that ↑↓ and ⏎ stopped working while the footer went on advertising
        // them.
        //
        // Reload keeps ⌘R and configure takes ⌘⏎, since a plain letter is a
        // search term.
        if nav.mode == .extensions {
            // Built where it is needed rather than up front: this is a merge of
            // three lists plus a sort and a filter, and it ran on every key
            // event including the ones this branch doesn't handle.
            func visibleRows() -> [ExtensionRow] {
                ExtensionCatalog.browseRows(
                    ExtensionCatalog.rows(catalogue: extensionCatalog.entries,
                                          installed: extensions.manifests,
                                          refused: extensions.refused,
                                          listings: extensionCatalog.listings,
                                          installedFrom: extensionCatalog.installedFrom),
                    query: extensionCatalog.query).shown
            }
            let onlyCommand = mods.intersection([.command, .control, .option, .shift]) == [.command]

            if onlyCommand {
                switch event.keyCode {
                // Not on autorepeat: holding it would otherwise issue one fetch
                // per event, each blocking a pool thread.
                case KeyCode.rKey where !event.isARepeat:
                    extensionCatalog.reload()
                    return true
                case KeyCode.returnKey, KeyCode.numpadEnter:
                    if let id = extensionCatalog.selectedID,
                       let row = visibleRows().first(where: { $0.id == id }),
                       row.isInstalled {
                        configureExtension(row)
                    }
                    return true
                // Leave every other ⌘ combination to the app: ⌘Q and friends.
                default: return false
                }
            }
            guard mods.intersection([.command, .control, .option]).isEmpty else { return false }

            switch Self.extensionsKeyAction(for: event) {
            case .back:         closeExtensionsBrowser()
            case .focusSearch:  extensionCatalog.focusSearch()
            case .appendToQuery(let typed):
                extensionCatalog.query += typed
                extensionCatalog.focusSearch()
            case .moveSelection(let delta):
                extensionCatalog.moveSelection(among: visibleRows(), by: delta)
            case .activate:
                switch extensionCatalog.selection {
                case .back:
                    closeExtensionsBrowser()
                // The same action the ⌘R hint names; the button is the mouse's
                // way to it and this is the keyboard's.
                case .retry:
                    extensionCatalog.reload()
                case .row, nil:
                    // An installed row with nothing to update has no install
                    // action left, and Enter used to sit there doing nothing
                    // while the footer advertised it. Opening its page is what
                    // the card's own button does, so Enter now agrees with it.
                    let rows = visibleRows()
                    if let id = extensionCatalog.selectedID,
                       let row = rows.first(where: { $0.id == id }),
                       row.isInstalled, !row.updateAvailable,
                       extensionCatalog.failure(for: id) == nil {
                        configureExtension(row, from: .extensions)
                    } else {
                        extensionCatalog.activateSelection(among: rows)
                    }
                }
            case .swallow:      break
            }
            return true
        }

        // Permissions: see permissionsKeyAction.
        if nav.mode == .permissions {
            let flags = mods.intersection([.command, .control, .option, .shift])
            switch Self.permissionsKeyAction(keyCode: event.keyCode, modifiers: flags) {
            case .back:             nav.mode = nav.permissionsReturnMode
            case .moveSelection(let delta):
                delta < 0 ? permissions.selectPrevious() : permissions.selectNext()
            // Each of these starts work (tccutil, a prompt, System Settings),
            // so a held key mustn't queue one per repeat.
            case .prompt:           if !event.isARepeat { permissions.promptSelected() }
            case .openInSettings:   if !event.isARepeat { permissions.openSelectedInSettings() }
            case .refresh:          if !event.isARepeat { permissions.refresh() }
            case .swallow:          break
            case nil:               return false
            }
            return true
        }

        // Phrases mode: ↑/↓ navigate every row (defaults + custom),
        // Space toggles the selected default, ⌘⌫ removes the selected
        // custom, ← returns to Settings. Typing / Tab / Enter for
        // adding still fall through to SwiftUI's TextField. Remove is ⌘⌫
        // rather than ⌫ because ⌫ is also what empties and cancels that field.
        if nav.mode == .phrases {
            let flags = mods.intersection([.command, .control, .option, .shift])
            if let destructive = Self.destructiveKeyAction(for: event) {
                guard let row = phrases.selectedRow, !row.isDefault else { return false }
                switch destructive {
                case .act:          phrases.removeSelected()
                case .ignoreRepeat: break
                }
                return true
            }
            guard flags.isEmpty else { return false }
            switch event.keyCode {
            case KeyCode.leftArrow:
                nav.mode = .settings
                return true
            case KeyCode.upArrow:
                phrases.selectPrevious()
                return true
            case KeyCode.downArrow:
                phrases.selectNext()
                return true
            case KeyCode.space:
                guard let row = phrases.selectedRow, row.isDefault else { return false }
                phrases.toggleSelected()
                return true
            default:
                return false
            }
        }

        // Other catalogues: the add field takes typing (and ⏎, which adds)
        // while it has focus, so this only sees what the field declines.
        // ⌘⌫ removes the selected repository, never the app's own.
        if nav.mode == .extensionSources {
            if let destructive = Self.destructiveKeyAction(for: event) {
                guard extensionSources.selectedRow?.isRemovable == true else { return false }
                if destructive == .act { extensionSources.removeSelected() }
                return true
            }
            switch Self.extensionSourcesKeyAction(for: event) {
            case .back:                    closeExtensionSources()
            case .focusField:              extensionSources.focusField()
            case .appendToDraft(let typed):
                extensionSources.draft += typed
                extensionSources.focusField()
            case .moveSelection(let delta): extensionSources.move(by: delta)
            case .sync:                    extensionCatalog.reload()
            case .swallow:                 break
            case nil:                      return false
            }
            return true
        }

        // In settings mode, the controller drives row selection and value
        // cycling on PanelNav so the SettingsView stays a pure renderer.
        if nav.mode == .settings {
            let flags = mods.intersection([.command, .control, .option, .shift])
            let plain = flags.isEmpty

            // Sidebar level: ↑↓ walk categories, →/Enter step into the rows.
            if !nav.settingsDetailFocused {
                switch event.keyCode {
                case KeyCode.upArrow where plain:
                    nav.selectPrevCategory()
                case KeyCode.downArrow where plain:
                    nav.selectNextCategory()
                case KeyCode.rightArrow where plain,
                     KeyCode.returnKey where plain,
                     KeyCode.numpadEnter where plain,
                     KeyCode.tab where plain:
                    // Does nothing on a category with no rows of its own.
                    nav.enterSettingsCategory()
                default:
                    return false
                }
                return true
            }

            // A text row being typed into owns the keyboard; the field's own
            // .onSubmit saves, and Esc or ⌫ when empty cancel it
            // (panelHandlesGlobalKey).
            // A field that has lost focus (a click elsewhere) has been
            // abandoned: put it back rather than leave keys going nowhere.
            if nav.extensionTextEdit != nil {
                if nav.editingText { return false }
                nav.cancelExtensionTextEdit()
            }

            // ⌘⌫ removes the extension whose list row or Remove row is
            // selected, and nothing else here: see destructiveKeyAction.
            if let id = nav.selectedRemovableExtension {
                switch Self.destructiveKeyAction(for: event) {
                case .act:          nav.onRemoveExtension(id); return true
                case .ignoreRepeat: return true
                case nil:           break
                }
            }

            switch Self.settingsDetailKeyAction(for: event, picking: nav.pickingValue,
                                                rightOpens: nav.selectedRowOpensOnRight) {
            case .ignoreRepeat:
                break
            case .back:
                // Out to the sidebar, or from an extension's page back to the
                // Extensions list.
                nav.settingsBack()
            case .step(let delta):
                delta < 0 ? nav.cycleBackward() : nav.cycleForward()
            case .moveRow(let delta):
                // Moving to another row settles a pick where it stands.
                nav.pickingValue = false
                delta < 0 ? nav.selectPrevRow() : nav.selectNextRow()
            case .activate:
                nav.activate()
            case nil:
                return false
            }
            return true
        }

        // Extension tab: ↑/↓ move the row selection and ⏎ runs the selected
        // row's return-bound action; every other plain key is offered to the
        // document's own bindings. Unbound keys are swallowed rather than
        // passed on — an extension tab must never be able to answer a
        // permission prompt on the Events tab by accident.
        if case .extensionTab(let id) = nav.mode {
            // The routing, ordering and repeat handling all live in
            // extensionTabKeyAction, where a test can see them.
            switch Self.extensionTabKeyAction(for: event, keys: extensions.tabKeys(id)) {
            case .forceRefresh:     extensions.forceRefresh(id)
            case .move(let delta):  extensions.moveSelection(on: id, by: delta)
            case .run(let key):     extensions.handle(key: key, on: id)
            case .swallow:          break
            case .passThrough:      return false
            }
            return true
        }

        // Usage tab: two focus levels. In the client list, ↑/↓ switch the
        // connected client and →/Enter steps into the detail pane. Inside the
        // detail, ↑/↓ scroll it and ← steps back out. Other keys are
        // swallowed so they don't leak through to the events store.
        if nav.mode == .usage {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            if nav.usageDetailFocused {
                switch event.keyCode {
                case KeyCode.rightArrow:
                    // Step forward through the carousel; a no-op on the last
                    // pane rather than wrapping, so → is a safe key to lean on.
                    nav.advanceUsagePane()
                case KeyCode.leftArrow:
                    // Walk back through the carousel, then out to the client
                    // list — one more press of the same key the user came in on.
                    if !nav.retreatUsagePane() { nav.usageDetailFocused = false }
                case KeyCode.upArrow:
                    // The history pane doesn't scroll, so ↑/↓ are free there.
                    if nav.usagePane == .history { nav.cycleUsageMetric(forward: false) }
                    else { scrollDetailBy(-40) }
                case KeyCode.downArrow:
                    if nav.usagePane == .history { nav.cycleUsageMetric(forward: true) }
                    else { scrollDetailBy(40) }
                case KeyCode.wKey where nav.usagePane == .history:
                    // Re-buckets cached entries; no rescan, so it lands instantly.
                    nav.cycleUsageWindow()
                case KeyCode.wKey where nav.selectedUsageClient == .pi:
                    // Both windows are already in the snapshot, so this is a repaint.
                    nav.cyclePiWindow()
                case KeyCode.rKey:
                    syncQuotaNow()
                case KeyCode.pKey:
                    nav.toggleQuotaTracking()
                    if nav.quotaTrackingEnabled { syncQuotaNow() }
                default:
                    break
                }
                return true
            }
            switch event.keyCode {
            case KeyCode.upArrow:
                nav.selectPrevUsageClient()
            case KeyCode.downArrow:
                nav.selectNextUsageClient()
            case KeyCode.rightArrow, KeyCode.returnKey, KeyCode.numpadEnter:
                // Entering always lands on the first carousel pane, so → from
                // the client list is a predictable two-press path to the graph.
                nav.usagePane = .quota
                nav.usageDetailFocused = true
            case KeyCode.rKey:
                syncQuotaNow()
            case KeyCode.pKey:
                nav.toggleQuotaTracking()
                // Immediate probe on resume so the user sees fresh data right
                // after the keystroke — otherwise they'd wait for the next
                // scheduled tick (up to the configured poll interval).
                if nav.quotaTrackingEnabled { syncQuotaNow() }
            default:
                break
            }
            return true
        }

        // Outcomes tab: a two-pane carousel. The Overview pane (Insights) is a
        // scroll page — ↑/↓ scroll, ⌘↑/↓ jump (see jumpToEdge), W cycles the
        // window, → steps into the Tickets list, and ticket rows open on click.
        // The Tickets pane is a list — ↑/↓ move the selection, ⏎ opens the row,
        // ⌫ dismisses, ← steps back to the Overview. Other plain keys are
        // swallowed so they don't leak through to the events store.
        if nav.mode == .outcomes {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            if nav.outcomesPane == .overview {
                switch event.keyCode {
                case KeyCode.upArrow:
                    scrollDetailBy(-40)
                case KeyCode.downArrow:
                    scrollDetailBy(40)
                case KeyCode.rightArrow:
                    nav.outcomesPane = .tickets
                case KeyCode.wKey:
                    nav.cycleInsightsWindow()
                default:
                    break
                }
                return true
            }
            switch event.keyCode {
            case KeyCode.leftArrow:
                nav.outcomesPane = .overview
            case KeyCode.upArrow:
                nav.moveOutcomeSelection(-1)
            case KeyCode.downArrow:
                nav.moveOutcomeSelection(1)
            case KeyCode.returnKey, KeyCode.numpadEnter:
                nav.activateSelectedOutcome()
            case KeyCode.delete, KeyCode.forwardDelete:
                nav.dismissSelectedOutcome()
            default:
                break
            }
            return true
        }

        if nav.mode == .prs {
            let plain = mods.intersection([.command, .control, .option, .shift]).isEmpty
            guard plain else { return false }
            switch event.keyCode {
            case KeyCode.escape:                       hidePanel()
            case KeyCode.upArrow:                      nav.movePullRequestSelection(-1)
            case KeyCode.downArrow:                    nav.movePullRequestSelection(1)
            case KeyCode.returnKey, KeyCode.numpadEnter: nav.openSelectedPullRequest()
            default: break
            }
            return true
        }

        // Only Events gets what follows. Without this, a mode that declined a
        // key fell through to bindings that include Return → approve.
        guard Self.eventsOwnsKeyboard(nav.mode) else { return false }

        // Events mode: filter out cmd/ctrl/opt-modified keys so app-level
        // shortcuts pass through to the responder chain. Shift is allowed
        // since we use Shift+S for the longer snooze.
        guard mods.intersection(blockingMods.union([.command])).isEmpty else {
            return false
        }
        let shifted = mods.contains(.shift)

        // History pane. The pane opens with the filter field unfocused, so this
        // branch owns the keyboard: ↑↓ move the row selection, ← steps back to
        // the live queue, / hands over to the field, and any printable
        // character seeds the filter and hands over — so type-to-filter costs
        // no extra keystroke despite the field not grabbing focus. Once the
        // field *is* first responder it consumes keys before NSWindow.keyDown;
        // ⏎ hands the rows back, and so does ⌫ on an empty filter.
        // Everything else is swallowed so live-queue shortcuts can't fire
        // against a pane they don't apply to.
        if nav.eventsPane == .history {
            switch Self.historyKeyAction(keyCode: event.keyCode,
                                         characters: event.charactersIgnoringModifiers) {
            case .back:
                nav.eventsPane = .live
            case .focusFilter:
                nav.focusHistoryFilter()
            case .appendToFilter(let typed):
                nav.historyQuery += typed
                nav.focusHistoryFilter()
            case .moveSelection(let delta):
                nav.moveHistorySelection(delta)
            case .focusSession:
                if let session = nav.selectedHistoryRecord?.liveSession(in: sessions.sessions) {
                    focusSession(session)
                }
            case .swallow:
                break
            }
            return true
        }

        // Clear all asks first. C confirms; anything else backs out, and the
        // key is swallowed so a stray ⌫ can't also deny a prompt.
        if nav.confirmingClear {
            switch Self.clearConfirmKeyAction(keyCode: event.keyCode, shifted: shifted,
                                              isRepeat: event.isARepeat) {
            case .clear:        nav.confirmingClear = false; store.clearFeed()
            case .cancel:       nav.confirmingClear = false
            case .ignoreRepeat: break
            }
            return true
        }

        // F hands the keyboard to the tag chips. While they have it, every key
        // is theirs: list keys must not act on rows the user is not steering.
        if nav.chipsFocused {
            guard !store.presentTags.isEmpty else {
                nav.chipsFocused = false
                return true
            }
            let present = store.presentTags
            let current = FeedChip.focusTarget(last: nav.chipCursor, among: present)
            let action = Self.chipKeyAction(keyCode: event.keyCode, shifted: shifted)
            switch action {
            case .move(let delta):
                nav.chipCursor = current.moved(by: delta, among: present)
            case .toggle, .only:
                nav.chipCursor = current
                store.tagFilter.apply(current, only: action == .only, among: present)
            case .back:
                nav.chipsFocused = false
            case .swallow:
                break
            }
            return true
        }
        if event.keyCode == KeyCode.fKey, !shifted, !store.presentTags.isEmpty {
            nav.chipCursor = FeedChip.focusTarget(last: nav.chipCursor, among: store.presentTags)
            nav.chipsFocused = true
            return true
        }

        // S/Shift+S handled before the no-shift switch since both variants
        // are valid; everything else requires no shift.
        if event.keyCode == KeyCode.sKey {
            snoozeSelected(for: shifted ? 15 * 60 : 5 * 60)
            return true
        }
        guard !shifted else { return false }

        switch event.keyCode {
        case KeyCode.space, KeyCode.rightArrow:
            guard let selected = store.selectedEvent, !selected.members.isEmpty else { return false }
            if event.keyCode == KeyCode.space { store.toggleExpanded(id: selected.id) }
            else { store.setExpanded(id: selected.id, true) }
        case KeyCode.leftArrow:
            guard let selected = store.selectedEvent, !selected.members.isEmpty else { return false }
            store.setExpanded(id: selected.id, false)
        case KeyCode.uKey:
            if let selected = store.selectedEvent { store.toggleRead(id: selected.id) }
        case KeyCode.aKey:
            store.markAllRead()
        case KeyCode.cKey:
            if !event.isARepeat, store.events.contains(where: \.isFeed) { nav.confirmingClear = true }
        case KeyCode.upArrow:
            store.selectPrevious()
        case KeyCode.downArrow:
            store.selectNext()
        case KeyCode.returnKey, KeyCode.numpadEnter:
            actOnSelected(approve: true)
        case KeyCode.oKey:
            actOnSelected(approve: false)
        case KeyCode.rKey, KeyCode.delete, KeyCode.forwardDelete:
            dismissSelected()
        case KeyCode.mKey:
            toggleGlobalMute()
        case KeyCode.hKey:
            nav.eventsPane = .history
        default:
            return false
        }
        return true
    }

    // What a key does while the tag chips have the keyboard. Pure for the same
    // reason historyKeyAction is: the leak this guards against, list keys
    // acting behind the chips, is a routing bug nothing visible would show.
    static func chipKeyAction(keyCode: UInt16, shifted: Bool) -> FeedChipKeyAction {
        switch keyCode {
        case KeyCode.leftArrow:                          return .move(-1)
        case KeyCode.rightArrow:                         return .move(1)
        case KeyCode.returnKey, KeyCode.numpadEnter:     return shifted ? .only : .toggle
        case KeyCode.space:                              return .toggle
        case KeyCode.downArrow, KeyCode.fKey:            return .back
        default:                                         return .swallow
        }
    }

    // What a keystroke does in the history pane, as a value. Pure so the routing
    // can be asserted directly: the arrow keys leaking into the filter was a
    // routing bug, and nothing about the layout or the footer would have caught it.
    enum HistoryKeyAction: Equatable {
        case back
        case focusFilter
        case appendToFilter(String)
        // ↑↓ by one row. ⌘↑↓ never reaches here — it's dispatched earlier via
        // jumpToEdge, which every page shares.
        case moveSelection(Int)
        // ⏎ brings the selected row's session forward, while it is still running.
        case focusSession
        // Never falls through to the live queue's shortcuts — they don't apply
        // to a log, and a → key repeat landing in the filter is
        // exactly what this stops.
        case swallow
    }

    // ⌘R on an extension tab: refetch now, whatever the floor says.
    //
    // Pure so the *ordering* is testable, which is what actually went wrong:
    // the branch was written after the handler's `guard plain else { return
    // false }`, so it could never run, and its own comment claimed otherwise.
    // Not on autorepeat, matching the extensions browser — holding it would
    // otherwise issue one spawn per event.
    static func isForceRefresh(keyCode: UInt16,
                               modifiers: NSEvent.ModifierFlags,
                               isRepeat: Bool) -> Bool {
        modifiers.intersection([.command, .control, .option, .shift]) == [.command]
            && keyCode == KeyCode.rKey
            && !isRepeat
    }

    // What a key does on an extension's tab.
    enum ExtensionTabKeyAction: Equatable {
        case forceRefresh
        case move(Int)
        // One of the document's bindings: "return", or a single character.
        case run(String)
        // The tab's key but nothing to do: an unbound key, or a held one.
        case swallow
        // A combination the tab doesn't own, left to AppKit and the app's menu.
        case passThrough
    }

    // ⌘R comes first, because the plain-key check below turns away anything
    // with a modifier. An earlier version put it after that check while a
    // comment said it came before, so the key did nothing while the footer
    // advertised it.
    //
    // Every document binding spawns the extension, so a held ⏎ or letter is
    // swallowed after its first press: the branch used to hand the extension
    // one invocation per autorepeat, and holding ⏎ on a row that opens a link
    // opened it over and over. The arrows only move the selection and keep
    // their repeat.
    //
    // `keys` is what this tab answers (ExtensionHost.tabKeys), the same value
    // its footer is drawn from. A key the tab doesn't answer is swallowed, not
    // passed on: it is still this tab's key, just one with nothing to do.
    static func extensionTabKeyAction(keyCode: UInt16, characters: String?,
                                      modifiers: NSEvent.ModifierFlags,
                                      isRepeat: Bool,
                                      keys: ExtensionHost.TabKeys = .view) -> ExtensionTabKeyAction {
        let modifiers = modifiers.intersection([.command, .control, .option, .shift])
        if isForceRefresh(keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat) {
            return keys.refresh == nil ? .swallow : .forceRefresh
        }
        guard modifiers.isEmpty else { return .passThrough }
        switch keyCode {
        case KeyCode.upArrow:   return .move(-1)
        case KeyCode.downArrow: return .move(1)
        default:                break
        }
        guard !isRepeat, keys.actions else { return .swallow }
        if keyCode == KeyCode.returnKey || keyCode == KeyCode.numpadEnter { return .run("return") }
        if let typed = characters?.lowercased(), typed.count == 1 { return .run(typed) }
        return .swallow
    }

    // What the tab calls, so the modifier masking and the repeat flag can't be
    // got wrong at the call site. Arrows arrive with .function and
    // .numericPad set, caps lock with .capsLock; none of them count.
    static func extensionTabKeyAction(for event: NSEvent,
                                      keys: ExtensionHost.TabKeys = .view) -> ExtensionTabKeyAction {
        extensionTabKeyAction(keyCode: event.keyCode,
                              characters: event.charactersIgnoringModifiers,
                              modifiers: event.modifierFlags,
                              isRepeat: event.isARepeat,
                              keys: keys)
    }

    // What a key does on the extensions browser. Pure and beside
    // historyKeyAction for the same reason that one is: this is a table, and a
    // table is worth asserting rather than reasoning about — the first version
    // of this page's key handling was wrong in a way no test could see because
    // there was nothing to test.
    enum ExtensionsKeyAction: Equatable {
        case back
        case focusSearch
        case appendToQuery(String)
        case moveSelection(Int)
        case activate
        // Never falls through to the tab shortcuts below — they act on a list
        // this page isn't showing.
        case swallow
    }

    enum SettingsDetailKeyAction: Equatable {
        // A held ⏎, Space or opening →: swallowed, so it can't open a page
        // and then fire that page's first row, or flip a toggle back and forth.
        case ignoreRepeat
        case back
        case step(Int)
        case moveRow(Int)
        case activate
    }

    // Settings' rows, once a category is open. While a value row is being
    // picked ←/→ step its value. Otherwise ← backs out to the categories, the
    // same ← the Usage tab uses, and → steps nothing (cycleForward only acts
    // mid-pick), so no row acts on an arrow. Space / ⏎ act on the row, and on
    // a value row start or settle a pick.
    //
    // On the Extensions list, → opens the selected row's page as ⏎ does, since
    // every row there is a door (`rightOpens`); it is never a value change.
    static func settingsDetailKeyAction(for event: NSEvent, picking: Bool,
                                        rightOpens: Bool) -> SettingsDetailKeyAction? {
        settingsDetailKeyAction(keyCode: event.keyCode,
                                modifiers: event.modifierFlags.intersection([.command, .control, .option, .shift]),
                                picking: picking, rightOpens: rightOpens, isRepeat: event.isARepeat)
    }

    static func settingsDetailKeyAction(keyCode: UInt16,
                                        modifiers: NSEvent.ModifierFlags,
                                        picking: Bool,
                                        rightOpens: Bool = false,
                                        isRepeat: Bool = false) -> SettingsDetailKeyAction? {
        let action = settingsDetailKeyActionIgnoringRepeat(keyCode: keyCode, modifiers: modifiers,
                                                           picking: picking, rightOpens: rightOpens)
        // Moving and stepping repeat as they always have; acting doesn't.
        if isRepeat, action == .activate { return .ignoreRepeat }
        return action
    }

    private static func settingsDetailKeyActionIgnoringRepeat(keyCode: UInt16,
                                                               modifiers: NSEvent.ModifierFlags,
                                                               picking: Bool,
                                                               rightOpens: Bool) -> SettingsDetailKeyAction? {
        switch (keyCode, modifiers) {
        case (KeyCode.leftArrow, []):                return picking ? .step(-1) : .back
        case (KeyCode.rightArrow, []):               return !picking && rightOpens ? .activate : .step(1)
        case (KeyCode.upArrow, []), (KeyCode.tab, .shift):  return .moveRow(-1)
        case (KeyCode.downArrow, []), (KeyCode.tab, []):    return .moveRow(1)
        case (KeyCode.returnKey, []), (KeyCode.numpadEnter, []), (KeyCode.space, []):
            return .activate
        default:
            return nil
        }
    }

    // What a key does on Other catalogues. ⏎ opens the add field (it adds
    // once the field has it), / does the same, and a printable key starts the
    // entry, as the browser's search does. ⌘R syncs, not on autorepeat, since
    // each one is a fetch. ⌘⌫ is destructiveKeyAction's. Other ⌘ combinations
    // go on to the app; every other plain key is swallowed so none reaches
    // Events.
    enum ExtensionSourcesKeyAction: Equatable {
        case back
        case focusField
        case appendToDraft(String)
        case moveSelection(Int)
        case sync
        case swallow
    }

    static func extensionSourcesKeyAction(for event: NSEvent) -> ExtensionSourcesKeyAction? {
        extensionSourcesKeyAction(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                                  modifiers: event.modifierFlags.intersection([.command, .control, .option, .shift]),
                                  isRepeat: event.isARepeat)
    }

    static func extensionSourcesKeyAction(keyCode: UInt16, characters: String?,
                                          modifiers: NSEvent.ModifierFlags,
                                          isRepeat: Bool = false) -> ExtensionSourcesKeyAction? {
        if modifiers == .command {
            guard keyCode == KeyCode.rKey else { return nil }
            return isRepeat ? .swallow : .sync
        }
        guard modifiers.intersection([.command, .control, .option]).isEmpty else { return nil }
        switch keyCode {
        case KeyCode.leftArrow:                            return .back
        case KeyCode.upArrow:                              return .moveSelection(-1)
        case KeyCode.downArrow:                            return .moveSelection(1)
        case KeyCode.slash, KeyCode.returnKey, KeyCode.numpadEnter:
            return isRepeat ? .swallow : .focusField
        default:
            guard let characters, isFilterInput(characters) else { return .swallow }
            return .appendToDraft(characters)
        }
    }

    enum PermissionsKeyAction: Equatable {
        case back
        case moveSelection(Int)
        case prompt
        case openInSettings
        case refresh
        case swallow
    }

    enum PostUpdateKeyAction: Equatable {
        case moveFocus(PostUpdateFocus)
        case turnOn
        case dismiss
        case swallow
    }

    // Tab and ⇧Tab walk the two buttons while the companion card shows, and ⏎
    // presses the focused one. With no card there is one button, so Tab has
    // nowhere to go. Every other key is swallowed so none reaches Events.
    static func postUpdateKeyAction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags,
                                    focus: PostUpdateFocus, offerShowing: Bool) -> PostUpdateKeyAction {
        switch (keyCode, modifiers) {
        case (KeyCode.tab, []), (KeyCode.tab, .shift):
            return offerShowing ? .moveFocus(focus.other) : .swallow
        case (KeyCode.returnKey, []), (KeyCode.numpadEnter, []):
            return offerShowing && focus == .turnOn ? .turnOn : .dismiss
        default:
            return .swallow
        }
    }

    // ↑↓ pick a grant, ⏎ prompts for it, ⌘⏎ opens its pane in System Settings,
    // ⌘R probes again, ← goes back to Settings or setup. Other plain keys are
    // swallowed so none reaches Events; other ⌘ combos go on to the app.
    static func permissionsKeyAction(keyCode: UInt16,
                                     modifiers: NSEvent.ModifierFlags) -> PermissionsKeyAction? {
        switch (keyCode, modifiers) {
        case (KeyCode.leftArrow, []):                          return .back
        case (KeyCode.upArrow, []):                            return .moveSelection(-1)
        case (KeyCode.downArrow, []):                          return .moveSelection(1)
        case (KeyCode.returnKey, []), (KeyCode.numpadEnter, []): return .prompt
        case (KeyCode.returnKey, .command), (KeyCode.numpadEnter, .command):
            return .openInSettings
        case (KeyCode.rKey, .command):                         return .refresh
        default:
            return modifiers.contains(.command) ? nil : .swallow
        }
    }

    // What the page calls, so the repeat flag can't be dropped at the call
    // site: a held ⏎ must not install, nor answer the confirmation it just
    // asked for.
    static func extensionsKeyAction(for event: NSEvent) -> ExtensionsKeyAction {
        extensionsKeyAction(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                            isRepeat: event.isARepeat)
    }

    static func extensionsKeyAction(keyCode: UInt16,
                                    characters: String?,
                                    isRepeat: Bool = false) -> ExtensionsKeyAction {
        switch keyCode {
        // ⏎ starts work (an install, a confirmation, a reload), so its
        // autorepeat is swallowed rather than acted on.
        case KeyCode.returnKey where isRepeat, KeyCode.numpadEnter where isRepeat:
            return .swallow
        case KeyCode.leftArrow:
            return .back
        case KeyCode.slash:
            return .focusSearch
        case KeyCode.upArrow:
            return .moveSelection(-1)
        case KeyCode.downArrow:
            return .moveSelection(1)
        case KeyCode.returnKey, KeyCode.numpadEnter:
            return .activate
        default:
            // Same input test the history filter uses, and for the same reason:
            // AppKit reports arrows and function keys as private-use scalars,
            // which are neither control characters nor illegal ones, so "not a
            // control character" would seed the query with invisible junk and
            // hand the field focus off the back of it.
            guard let characters, isFilterInput(characters) else { return .swallow }
            return .appendToQuery(characters)
        }
    }

    static func historyKeyAction(keyCode: UInt16,
                                 characters: String?) -> HistoryKeyAction {
        switch keyCode {
        case KeyCode.leftArrow:
            return .back
        case KeyCode.slash:
            return .focusFilter
        case KeyCode.upArrow:
            return .moveSelection(-1)
        case KeyCode.downArrow:
            return .moveSelection(1)
        case KeyCode.returnKey, KeyCode.numpadEnter:
            return .focusSession
        default:
            guard let characters, isFilterInput(characters) else { return .swallow }
            return .appendToFilter(characters)
        }
    }

    // A keystroke that should start filtering history rather than be swallowed.
    // Tested for what it *is* rather than what it isn't: AppKit reports arrows,
    // function keys and Home/End/Page as private-use codepoints from U+F700 up,
    // and those are neither control characters nor illegal ones, so a "not a
    // control character" test let them into the filter as invisible junk (and
    // handed the field focus off the back of it, which killed ← as the way out).
    // Deliberately not restricted to ASCII — the records hold branch names,
    // tickets and session labels, so a non-Latin keyboard has to filter too.
    static let filterInput = CharacterSet.alphanumerics
        .union(.punctuationCharacters)
        .union(.symbols)
        .union(CharacterSet(charactersIn: " "))

    static func isFilterInput(_ characters: String) -> Bool {
        guard characters.count == 1, let scalar = characters.unicodeScalars.first else { return false }
        return filterInput.contains(scalar)
    }

    // Events-tab keyboard toggle for the global timed mute — mirrors the
    // header bell. Mutes for the configured default duration, or resumes if
    // already muted. (In the Sessions tab, M mutes the selected session; both
    // read as "M = mute", scoped to the tab.)
    private func toggleGlobalMute() {
        if nav.isMuted { resumeNotifications() }
        else { muteFor(minutes: nav.muteDurationMinutes) }
    }

    private func snoozeSelected(for seconds: TimeInterval) {
        guard let event = store.selectedEvent,
              event.kind == .permission,
              event.hasActionButton
        else { return }
        snoozeEvent(event, for: seconds)
    }

    // MARK: - Actions

    // Acting on a nudge: hide the app (so system frontmost reverts naturally),
    // then dispatch AppActivator to bring the target app forward and optionally
    // send the approval keystroke. Hiding *before* the dispatch matters — if we
    // stayed active, the Enter keystroke can land in our process instead of the
    // target's key window.
    private func actOnSelected(approve: Bool) {
        guard let event = store.selectedEvent else { return }
        let sendApproval = approve && event.hasActionButton

        // A feed event opens its link and stays listed, read; one without a
        // link is simply done. ⏎ on one whose extension gave it an action
        // sends that instead; O never does. An MCP client's nudge with no link
        // takes you back to where it came from.
        if event.isFeed {
            let canSend = event.extensionID.map(extensions.canPerformFeedAction) ?? false
            if Self.feedOutcome(event, approve: approve, canSend: canSend) == .sendAction,
               sendFeedAction(event) { return }
            if event.url != nil {
                openFeedEvent(event)
            } else {
                store.remove(id: event.id)
                if event.source == .mcp {
                    returnTo(event)
                } else if store.events.isEmpty {
                    hidePanel()
                }
            }
            return
        }
        store.remove(id: event.id)

        // Approve a blocking permission by writing "allow" to its FIFO; the agent
        // then skips its own prompt. This path doesn't hand focus to the editor,
        // so keep the panel up while other prompts remain (lets the user triage
        // a queue of approvals), closing only once the list empties. Deny is the
        // Dismiss gesture (see dismissSelected), NOT this path.
        if sendApproval, let fifo = event.fifoPath {
            if store.events.isEmpty { hidePanel() }
            DispatchQueue.global(qos: .userInitiated).async {
                Self.writeFIFO(fifo, .allow)
            }
            return
        }

        // 'O' on a blocking permission hands it to the agent's own prompt, as a
        // banner body tap does (see bannerReply).
        if let fifo = event.fifoPath {
            DispatchQueue.global(qos: .userInitiated).async { Self.writeFIFO(fifo, .release) }
        }

        // Every remaining path hands focus to the source app — either jumping
        // to the editor ('O' / a stop event) or sending the approval keystroke
        // into its key window. Hide the panel first, unconditionally: our panel
        // is floating, pinned, and joins all spaces, so leaving it up keeps
        // StackNudge frontmost and the jump silently appears not to happen when
        // other events are still listed. Matches focusSelectedSession and the
        // banner-click path. The 0.15s settle lets our deactivation land before
        // the target is raised (without it an approval keystroke can hit our
        // own process instead of the target's key window).
        // tmux-hosted event: focus the pane via the tmux server (no bundleID
        // resolves under tmux). Exclusive — return even if the pane can't be
        // resolved, so we never fall through and raise Terminal.app.
        if event.termProgram == "tmux" || event.terminalApp == "tmux" {
            hidePanel()
            dispatchTmuxFocus(agentPID: event.agentPID, shellPID: event.shellPID, settle: true)
            return
        }
        guard let bundleID = event.bundleID else { return }
        hidePanel()
        DispatchQueue.global(qos: .userInitiated).async {
            Thread.sleep(forTimeInterval: 0.15)
            Self.focusHerdrPane(pids: [event.agentPID, event.shellPID])
            AppActivator.activate(
                bundleID: bundleID,
                windowTitle: event.windowTitle,
                ipcHook: event.ipcHook,
                projectPath: event.projectPath,
                sessionID: event.sessionID,
                sendApproval: sendApproval,
                agent: event.agent
            )
        }
    }

    // A service extension's feed goes into Events beside GitHub's and the
    // scripts', under its own source and cap.
    private func wireExtensionFeed() {
        extensions.onFeed = { [weak self] id, name, post in
            self?.store.append(.feed(source: .extension, tag: post.tag, severity: post.severity,
                                     title: post.title, message: post.message, url: post.url,
                                     key: post.key, name: name, extensionID: id, action: post.action,
                                     session: post.session))
        }
        // session:deliver: which session a handle is now, and a line in
        // Events for every note that reached a session's socket.
        extensions.deliveryTarget = { [weak self] handle in
            self.flatMap { SessionDelivery.target(handle, in: $0.sessions.sessions) }
        }
        extensions.onDelivery = { [weak self] record in
            self?.store.append(SessionDelivery.auditEvent(record))
        }
        extensions.onRetract = { [weak self] id, key in self?.store.retract(key: key, extensionID: id) }
        extensions.onFeedActionsLapsed = { [weak self] id in self?.store.dropActions(extensionID: id) }
        extensions.actionsEnabled = { [weak self] in self?.nav.extensionActionsEnabled ?? false }
        extensions.onFocus = { [weak self] id, handle in
            guard let self else { return }
            guard let session = ExtensionCommands.session(for: handle, in: self.sessions.sessions) else {
                return self.extensions.logCommand(id, "focus refused \u{2014} no session \(handle)")
            }
            self.focusSession(session)
        }
        extensions.onOpenPanel = { [weak self] id, tab in
            guard let self else { return }
            guard let target = ExtensionCommands.panelTarget(for: tab) else {
                return self.extensions.logCommand(id, "open-panel refused \u{2014} no tab \(tab)")
            }
            if let why = ExtensionCommands.openPanelRefusal(mode: self.nav.mode,
                                                            escapeCancels: self.nav.escapeCancels) {
                return self.extensions.logCommand(id, "open-panel refused \u{2014} \(why)")
            }
            if target.category == .integrations {
                self.nav.openGitHubActivity(settingsShowing: self.nav.mode == .settings)
            }
            self.nav.mode = target.mode
            self.showPanel()
        }
    }

    enum FeedOutcome: Equatable {
        case sendAction, open, done
    }

    // What ⏎ (`approve`) or O does on a feed event. Only ⏎ sends an
    // extension's action, and only while the extension can take it; otherwise
    // the event opens its link, or is done.
    static func feedOutcome(_ event: NudgeEvent, approve: Bool, canSend: Bool) -> FeedOutcome {
        if approve, canSend, event.feedAction != nil, event.key != nil { return .sendAction }
        return event.url == nil ? .done : .open
    }

    // ⏎ on an extension's event with an action sends the action instead of
    // opening a link. False when there's nothing to send, or nobody to send it
    // to, and then ⏎ does what it does on any feed event.
    private func sendFeedAction(_ event: NudgeEvent) -> Bool {
        guard let action = event.feedAction, let key = event.key, let id = event.extensionID,
              extensions.performFeedAction(action, key: key, session: event.feedSession, on: id) else { return false }
        store.actionSent(id: event.id)
        return true
    }

    // Where an MCP nudge came from: its session's terminal tab while that
    // session is running, else the app that launched the client (Claude
    // Desktop), else nowhere. See MCPNudge.
    private func returnTo(_ event: NudgeEvent) {
        if let session = MCPNudge.liveSession(for: event, in: sessions.sessions) {
            focusSession(session)
            return
        }
        guard let bundleID = event.bundleID,
              let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else {
            if store.events.isEmpty { hidePanel() }
            return
        }
        hidePanel()
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func openFeedEvent(_ event: NudgeEvent) {
        store.setRead(id: event.id, true)
        guard let url = event.url else { return }
        hidePanel()
        NSWorkspace.shared.open(url)
    }

    private func dismissSelected() {
        guard let event = store.selectedEvent else { return }
        // Dismissing a permission the hook is blocking on = deny it, so the
        // agent gets an answer instead of hanging to its 550s timeout.
        if let fifo = event.fifoPath {
            DispatchQueue.global(qos: .userInitiated).async {
                Self.writeFIFO(fifo, .deny)
            }
        }
        store.remove(id: event.id)
        // Auto-close once the list empties, unless the user opted to keep the
        // panel open (Settings → Keep open when empty).
        if store.events.isEmpty, !nav.keepOpenWhenEmpty { hidePanel() }
    }

    // MARK: - Sessions actions

    private func selectNextSession() {
        guard !sessions.sessions.isEmpty else { return }
        let pids = sessions.sessions.map(\.pid)
        let idx = sessions.selectedPID.flatMap(pids.firstIndex(of:)) ?? -1
        sessions.selectedPID = pids[min(idx + 1, pids.count - 1)]
    }

    private func selectPrevSession() {
        guard !sessions.sessions.isEmpty else { return }
        let pids = sessions.sessions.map(\.pid)
        let idx = sessions.selectedPID.flatMap(pids.firstIndex(of:)) ?? 0
        sessions.selectedPID = pids[max(idx - 1, 0)]
    }

    // MARK: - Resume / new session

    // O: the newest Claude Code sessions not already running, to resume in a
    // terminal window. Transcripts are read off the main thread.
    private func showResumeMenu() {
        let running = Set(sessions.sessions.compactMap(\.claudeSessionID))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let recent = RecentSessions.load(excluding: running)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let items = recent.map { session in
                    SessionMenuItem(title: "\(session.project) · \(session.title)",
                                    detail: RelativeTime.string(session.date)) { [weak self] in
                        self?.launch(cwd: session.cwd, command: SessionLauncher.resumeCommand(session))
                    }
                }
                self.popUpSessionMenu(heading: "Resume a session", items: items,
                                      empty: "No recent Claude Code sessions")
            }
        }
    }

    // T: a new Claude Code session in a repo. The repos under
    // STACKNUDGE_CHECKOUTS_ROOT when set, else the folders of recent sessions,
    // which are the repos actually worked in.
    private func showNewSessionMenu() {
        let root = ConfigFile.read()["STACKNUDGE_CHECKOUTS_ROOT"].map { ($0 as NSString).expandingTildeInPath }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let folders: [String]
            if let root, !root.isEmpty {
                folders = SessionLauncher.repos(in: root).map { "\(root)/\($0)" }
            } else {
                var seen = Set<String>()
                folders = RecentSessions.load(limit: 40).map(\.cwd).filter { seen.insert($0).inserted }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let items = folders.map { folder in
                    SessionMenuItem(title: (folder as NSString).lastPathComponent,
                                    detail: (folder as NSString).abbreviatingWithTildeInPath) { [weak self] in
                        self?.launch(cwd: folder, command: "claude")
                    }
                }
                self.popUpSessionMenu(heading: "New session in", items: items,
                                      empty: "No repos found; set STACKNUDGE_CHECKOUTS_ROOT")
            }
        }
    }

    private func launch(cwd: String, command: String) {
        let terminal = SessionLauncher.terminal(configured: ConfigFile.read()["STACKNUDGE_SESSION_TERMINAL"])
        // Refused (a folder that can't be typed safely in this terminal): the
        // panel stays up and beeps rather than vanishing with nothing opened.
        guard SessionLauncher.open(cwd: cwd, command: command, in: terminal) else { return NSSound.beep() }
        hidePanel()
    }

    private struct SessionMenuItem {
        let title: String
        let detail: String
        let action: () -> Void
    }

    private final class MenuAction: NSObject {
        let run: () -> Void
        init(_ run: @escaping () -> Void) { self.run = run }
        @objc func fire() { run() }
    }

    // At the panel's top-left, so a keyboard-opened menu appears where the
    // eye already is rather than wherever the pointer was left.
    private func popUpSessionMenu(heading: String, items: [SessionMenuItem], empty: String) {
        let menu = NSMenu()
        let title = NSMenuItem(title: heading, action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        let targets = items.map { MenuAction($0.action) }
        if items.isEmpty {
            let none = NSMenuItem(title: empty, action: nil, keyEquivalent: "")
            none.isEnabled = false
            menu.addItem(none)
        }
        for (item, target) in zip(items, targets) {
            let entry = NSMenuItem(title: item.title, action: #selector(MenuAction.fire), keyEquivalent: "")
            entry.target = target
            entry.toolTip = item.detail
            menu.addItem(entry)
        }
        guard let view = panel.contentView else { return }
        withExtendedLifetime(targets) {
            _ = menu.popUp(positioning: menu.items.dropFirst().first, at: NSPoint(x: 16, y: view.bounds.height - 48), in: view)
        }
    }

    // ⌘↑/↓ — jump to the first / last session.
    private func selectFirstSession() { sessions.selectedPID = sessions.sessions.first?.pid }
    private func selectLastSession()  { sessions.selectedPID = sessions.sessions.last?.pid }

    // Dispatch ⌘↑/↓ to the current page's "jump to first/last". Selection-driven
    // pages move their selection (the viewport follows); the Usage detail pane
    // has no selection, so it scrolls to the edge. Returns false on screens with
    // nothing to jump so the keystroke passes through.
    private func jumpToEdge(top: Bool) -> Bool {
        switch nav.mode {
        case .events:
            // Each pane jumps its own list; without the branch ⌘↑↓ moved the
            // live queue's hidden selection while the user was reading history.
            switch nav.eventsPane {
            case .live:    top ? store.selectFirst() : store.selectLast()
            case .history: nav.jumpHistorySelection(toLast: !top)
            }
        case .sessions:
            guard sessions.renamingPID == nil else { return false }
            top ? selectFirstSession() : selectLastSession()
        case .usage:
            if nav.usageDetailFocused {
                // Nothing to jump to on the history pane — let the keystroke
                // through rather than inventing a behaviour for it.
                guard nav.usagePane != .history else { return false }
                scrollDetailToEdge(top: top)
            } else {
                top ? nav.selectFirstUsageClient() : nav.selectLastUsageClient()
            }
        case .prs:
            nav.jumpPullRequestSelection(toLast: !top)
        case .outcomes:
            // Overview pane scrolls; the tickets list jumps its selection.
            if nav.outcomesPane == .overview { scrollDetailToEdge(top: top) }
            else { nav.jumpOutcomeSelection(toLast: !top) }
        case .settings:
            // ⌘↑↓ walks categories rather than jumping to the first or last row:
            // the list is one category's worth now, so that was a short trip.
            top ? nav.selectPrevCategory() : nav.selectNextCategory()
        case .phrases:
            top ? phrases.selectFirst() : phrases.selectLast()
        case .extensionSources:
            extensionSources.jump(toLast: !top)
        case .permissions:
            permissions.selectEdge(top: top)
        case .extensions:
            extensionCatalog.selectEdge(
                among: ExtensionCatalog.browseRows(
                    ExtensionCatalog.rows(catalogue: extensionCatalog.entries,
                                          installed: extensions.manifests,
                                          refused: extensions.refused,
                                          listings: extensionCatalog.listings,
                                          installedFrom: extensionCatalog.installedFrom),
                    query: extensionCatalog.query).shown,
                top: top)
        default:
            return false  // modal / single-purpose screens have nothing to jump
        }
        return true
    }

    // Resolve the tmux target and focus its pane on a background queue — the
    // `ps` read in TmuxFocus.target must not run on the UI queue. `settle` waits
    // after a panel/app hide so StackNudge has resigned frontmost before the
    // pane is raised (matches the AppActivator.activate call sites).
    // Resolve the tmux pane from the agent process's live env, falling back to
    // the pane's shell. The agent pid is authoritative while it's alive, but
    // short-lived agents (pi, and anything run non-interactively) have already
    // exited by the time the user clicks the event — leaving nothing to read.
    // The pane's shell (SHELL_PID from walk_session_chain) outlives the agent
    // and carries the same TMUX_PANE/TMUX/LC_TERMINAL, so it recovers the pane
    // for a dead-agent event. nil pids are skipped; nil target is a no-op.
    private func dispatchTmuxFocus(agentPID: Int?, shellPID: Int?, settle: Bool) {
        DispatchQueue.global(qos: .userInitiated).async {
            if settle { Thread.sleep(forTimeInterval: 0.15) }
            let target = agentPID.flatMap { TmuxFocus.target(agentPID: $0) }
                ?? shellPID.flatMap { TmuxFocus.target(agentPID: $0) }
            guard let target else { return }
            AppActivator.focusTmux(pane: target.pane,
                                   socket: target.socket,
                                   hostBundleID: target.hostBundleID)
        }
    }

    // Inside Herdr the raised terminal shows whichever pane Herdr last had up,
    // so ask Herdr for the agent's own pane, before any approval keystroke is
    // sent. The shell outlives a finished agent. Background queue only.
    static func focusHerdrPane(pids: [Int?]) {
        guard let target = pids.lazy.compactMap({ $0 }).compactMap(HerdrFocus.target(pid:)).first
        else { return }
        HerdrFocus.focus(target)
    }

    private func focusSelectedSession() {
        guard let pid = sessions.selectedPID,
              let session = sessions.sessions.first(where: { $0.pid == pid })
        else { return }
        focusSession(session)
    }

    // Brings a live session's terminal tab forward: from the Sessions tab, and
    // from an MCP nudge that came from that session.
    private func focusSession(_ session: Session) {
        // tmux: no terminalApp→bundleID mapping applies (the host emulator isn't
        // in the process tree), so focus the pane via the tmux server instead.
        if session.terminalApp == "tmux" {
            hidePanel()
            // A session in the list is live, so its own pid resolves the pane;
            // no shell fallback needed (that's for dead-agent event focus).
            dispatchTmuxFocus(agentPID: session.pid, shellPID: nil, settle: true)
            return
        }
        guard let bundleID = bundleID(for: session.terminalApp) else { return }
        hidePanel()
        // session.tabId is the per-tab identity our terminal integrations
        // captured, but the underlying value differs per terminal — so it
        // has to reach AppActivator via the parameter that terminal's
        // activation path reads. VSCode/Cursor/Antigravity store
        // VSCODE_IPC_HOOK_CLI (→ ipcHook, disambiguates windows for
        // --reuse-window); iTerm2 stores its session GUID (→ sessionID,
        // selects the exact pane). Ghostty/Warp/Terminal fall back to
        // projectPath / AX tab-title and need neither. Without this the
        // captured tabId was dropped and focus landed on whatever window
        // the app last had frontmost.
        let ipcHook = VSCodeIntegration.isVSCodeHosted(session.terminalApp) ? session.tabId : nil
        let sessionID = session.terminalApp?.contains("iTerm") == true ? session.tabId : nil
        DispatchQueue.global(qos: .userInitiated).async {
            // Settle after hidePanel() above so StackNudge has resigned
            // frontmost before we raise the target — mirrors actOnSelected
            // and the banner-click path.
            Thread.sleep(forTimeInterval: 0.15)
            Self.focusHerdrPane(pids: [session.pid])
            AppActivator.activate(
                bundleID: bundleID,
                windowTitle: session.projectName,
                ipcHook: ipcHook,
                projectPath: session.projectPath,
                sessionID: sessionID,
                sendApproval: false,
                agent: session.agent
            )
        }
    }

    private func killSelectedSession() {
        guard let pid = sessions.selectedPID else { return }
        sessions.killSession(pid)
    }

    private func toggleMuteSelectedSession() {
        guard let pid = sessions.selectedPID,
              let session = sessions.sessions.first(where: { $0.pid == pid }) else { return }
        nav.toggleMute(for: session)
    }

    // Map a terminal/IDE process name to the launch-services bundle ID so
    // AppActivator can talk to the right app.
    private func bundleID(for terminalApp: String?) -> String? {
        guard let app = terminalApp else { return nil }
        if app.hasPrefix("Code") { return "com.microsoft.VSCode" }
        if app.hasPrefix("Cursor") { return "com.todesktop.230313mzl4w4u92" }
        switch app {
        case "iTerm2", "iTerm":     return "com.googlecode.iterm2"
        case "Warp", "WarpTerminal": return "dev.warp.Warp-Stable"
        case "Ghostty", "ghostty":   return "com.mitchellh.ghostty"
        case "Terminal":             return "com.apple.Terminal"
        default:                     return nil
        }
    }

    // MARK: - Show / hide

    // Toggle behaves on focus, not visibility: hotkey while panel is key hides it;
    // hotkey while the panel is hidden OR visible-but-defocused brings it forward.
    // In compact mode, hotkey toggles the expand state instead of show/hide so
    // the pill is always visible — that's the whole point of compact mode.
    private func toggle() {
        if nav.compactMode {
            if nav.compactExpanded {
                nav.compactExpanded = false
                applyCompactLayout()
            } else {
                expandFromCompact()
            }
            return
        }
        if panel.isKeyWindow {
            hidePanel()
        } else {
            showPanel()
        }
    }

    // Straight to Settings from outside the panel (the menu bar menu),
    // optionally on one category, rather than open-the-panel-then-find-the-tab.
    // On setup or an update screen it only brings the panel up, as ⌘, does.
    func showSettings(category: SettingsCategory? = nil) {
        if Self.canOpenSettings(mode: nav.mode,
                                permissionsReturnMode: nav.permissionsReturnMode,
                                orderedTabs: nav.orderedTabs) {
            nav.mode = .settings
            if let category { nav.settingsCategory = category }
        }
        showPanel()
    }

    // An extension's badge in the menu bar menu: its tab. Expands the widget
    // first, as its chip does (see PanelNav.openGlance).
    func openExtensionTab(_ id: String) {
        if Self.canOpenExtensionTab(id, mode: nav.mode,
                                    permissionsReturnMode: nav.permissionsReturnMode,
                                    orderedTabs: nav.orderedTabs) {
            if nav.compactMode, !nav.compactExpanded { expandFromCompact() }
            nav.mode = .extensionTab(id)
        }
        showPanel()
    }

    // Not from the setup or update screens, the same as Settings, and not to a
    // tab that went while the menu was open.
    static func canOpenExtensionTab(_ id: String, mode: PanelMode, permissionsReturnMode: PanelMode,
                                    orderedTabs: [PanelMode]) -> Bool {
        orderedTabs.contains(.extensionTab(id))
            && canOpenSettings(mode: mode, permissionsReturnMode: permissionsReturnMode, orderedTabs: orderedTabs)
    }

    // The Debug menu's extension entries, and choosing one.
    var extensionDebugMenus: [(id: String, name: String, entries: [ExtensionManifest.DebugEntry])] {
        extensions.debugMenus
    }

    func performExtensionDebug(_ entry: String, on id: String) {
        extensions.performDebug(entry, on: id)
    }

    func showPanel() {
        // In compact mode, "show" means "expand" — bringing back the full
        // panel rather than just raising the pill (which is already visible).
        if nav.compactMode {
            if !nav.compactExpanded { expandFromCompact() }
            else {
                NSApp.activate(ignoringOtherApps: true)
                panel.makeKeyAndOrderFront(nil)
            }
            refreshVisibleExtensionTab()
            return
        }
        positionPanel()  // re-resolve in case the user moved to a different display
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        usageSurfaceDidChange()
        refreshVisibleExtensionTab()
    }

    // ExtensionTabView.onAppear cannot see the panel coming back: it is ordered
    // out rather than torn down, so the view survives being hidden and never
    // appears again, leaving the pane on whatever it fetched before.
    //
    private func refreshVisibleExtensionTab() {
        guard case .extensionTab(let id) = nav.mode else { return }
        extensions.tabAppeared(id)
    }

    // NSApp.hide hides all our windows AND deactivates the app, so the system
    // frontmost reverts to whatever was active before the panel was summoned.
    private func hidePanel() {
        // History is a lookup, not a place to leave the panel parked — the
        // next summon should land on the live queue. Mirrors the Outcomes tab
        // resetting to its overview pane on each open.
        nav.eventsPane = .live
        nav.historyQuery = ""
        // An install waiting to be confirmed isn't confirmed by coming back.
        extensionCatalog.cancelConfirmation()
        // A value being picked settles where it stands, and a shortcut being
        // recorded keeps the old one.
        nav.pickingValue = false
        if nav.recordingSpeakHotkey { nav.cancelRecordingSpeakHotkey() }
        if nav.recordingHotkey { nav.cancelRecordingHotkey() }
        nav.confirmingClear = false
        nav.chipsFocused = false
        // Compact mode: "hide" means "collapse back to the pill," never
        // make the user lose their widget entirely. Esc / hotkey / focus
        // loss all funnel through here.
        if nav.compactMode {
            if nav.compactExpanded {
                nav.compactExpanded = false
                applyCompactLayout()  // cadence follows via the $compactExpanded sink
            }
            return
        }
        panel.orderOut(nil)
        NSApp.hide(nil)
        // Explicit: this path changes visibility without touching the flags.
        usageSurfaceDidChange()
    }

    // MARK: - Setup helpers

    // Restore the user's saved position if it still falls inside an attached
    // screen; otherwise fall back to top-right of whichever screen the
    // cursor's on. Re-arranged monitors or laptops opening lidless can leave
    // a saved origin pointing nowhere, so the validation is important.
    private func positionPanel() {
        // With the companion on, the panel opens beside the character instead
        // of at its own saved spot.
        if let character = MainActor.assumeIsolated({ companion?.visibleFrame }),
           let screen = NSScreen.screens.first(where: { $0.frame.intersects(character) }) ?? NSScreen.main {
            let frame = CompanionPlacement.panelFrame(character: character, visible: screen.visibleFrame,
                                                      size: panel.frame.size)
            panel.setFrameOrigin(frame.origin)
            return
        }
        let savedOrigin = Self.loadSavedPanelOrigin()
        if let origin = savedOrigin,
           NSScreen.screens.contains(where: { $0.frame.contains(origin) }) {
            panel.setFrameOrigin(origin)
            return
        }
        let screen = activeScreen()
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let origin = NSPoint(
            x: visible.maxX - size.width - 24,
            y: visible.maxY - size.height - 24
        )
        panel.setFrameOrigin(origin)
    }

    // MARK: - Panel size + origin persistence

    static func loadSavedPanelSize() -> NSSize {
        guard let dict = UserDefaults.standard.dictionary(forKey: panelSizeKey),
              let w = dict["width"] as? CGFloat,
              let h = dict["height"] as? CGFloat
        else { return panelDefaultSize }
        // Floor at the panel's minimum to defend against pathological values
        // — and to bump returning users with a saved size below the (now
        // larger) minimum up to a layout the footer hints actually fit in.
        return NSSize(width: max(w, panelMinWidth), height: max(h, panelMinHeight))
    }

    static func loadSavedPanelOrigin() -> NSPoint? {
        guard let dict = UserDefaults.standard.dictionary(forKey: panelOriginKey),
              let x = dict["x"] as? CGFloat,
              let y = dict["y"] as? CGFloat
        else { return nil }
        return NSPoint(x: x, y: y)
    }

    // Observe NSWindow resize/move so the user's preference is preserved
    // across launches, app updates, and reinstalls (UserDefaults lives at
    // ~/Library/Preferences/com.stackonehq.stack-nudge.plist).
    private func observePanelFrameChanges() {
        NotificationCenter.default.addObserver(
            forName: NSWindow.didResizeNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            guard let self, let panel = self.panel as NSWindow? else { return }
            // Don't persist the compact-widget frame as the user's panel
            // size — they'd lose their full-panel size every time they
            // switched modes.
            if self.nav.compactMode, !self.nav.compactExpanded { return }
            UserDefaults.standard.set(
                ["width": panel.frame.width, "height": panel.frame.height],
                forKey: Self.panelSizeKey
            )
        }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            guard let self, let panel = self.panel as NSWindow? else { return }
            // Compact widget: don't persist the moved origin here. Persistence
            // happens on mouse-up — the corner (snap on) or the free origin
            // (snap off). Here we just record that movement happened during the
            // current mouse-down so the mouse-up monitor knows whether to act.
            if self.ignoringProgrammaticMove { return }
            if self.nav.compactMode, !self.nav.compactExpanded {
                self.compactMovedSinceMouseDown = true
                return
            }
            UserDefaults.standard.set(
                ["x": panel.frame.origin.x, "y": panel.frame.origin.y],
                forKey: Self.panelOriginKey
            )
        }
    }

    // Pick the screen the user is most likely looking at: the one under
    // the mouse cursor. Falls back to NSScreen.main if for some reason we
    // can't resolve a screen (e.g., headless or screens just being
    // reconfigured). Cursor location works regardless of which app or
    // window has focus, and is what most multi-screen mac apps use.
    private func activeScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        if let match = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return match
        }
        return NSScreen.main ?? NSScreen.screens.first ?? panel.screen ?? NSScreen()
    }

    // A failure only costs MCP clients their server: the hook socket and
    // everything else carry on, so it's logged rather than shown.
    private func startMCPServer() {
        let context = MCPAppContext(nav: nav, store: store, sessions: sessions,
                                    muteFor: { [weak self] minutes, sparing in
                                        self?.muteFor(minutes: minutes, sparingPrompts: sparing)
                                    },
                                    resume: { [weak self] in self?.resumeNotifications() })
        let server = MCPServer(socketPath: MCPServer.defaultSocketPath, context: context)
        context.server = server
        context.extensions = extensions
        do {
            try server.start()
            mcpServer = server
            mcpChanges = MCPChangeWatcher(server: server, nav: nav, store: store, sessions: sessions)
            mcpChanges?.onSettingChanged = { [weak self] key, value, by in
                self?.extensions.broadcast(event: "settings", fields: ["key": .string(key), "value": .string(value),
                                                                       "by": .string(by)])
            }
            // Extensions' tools and event types come and go with them. A
            // service's every state change lands here, so clients are told
            // only when what's offered actually differs: a restart would
            // otherwise have them fetch the same list several times over.
            // The name counts too, since each tool's description carries it.
            var offeredTools: ([[String]], [[ExtensionMCP.Tool]]) = ([], [])
            extensions.onMCPChanged = { [weak self, weak server] in
                guard let self, let server else { return }
                let contributions = self.extensions.mcpContributions
                let types = Dictionary(uniqueKeysWithValues: contributions.map {
                    ($0.id, $0.mcp.eventTypes(owner: $0.id))
                })
                if server.events.replaceExtensionTypes(types) { server.eventsListChanged() }
                let tools = (contributions.map { [$0.id, $0.name] }, contributions.map(\.mcp.tools))
                guard tools != offeredTools else { return }
                offeredTools = tools
                server.toolsListChanged()
            }
            extensions.onMCPEvent = { [weak server] name, data, eventID in
                server?.emit(name, data: data, eventID: eventID)
            }
        } catch {
            FileHandle.standardError.write(Data("stack-nudge: MCP server failed to start: \(error)\n".utf8))
        }
    }

    private func startListener() {
        let installDir = ("~/.stack-nudge" as NSString).expandingTildeInPath
        try? FileManager.default.createDirectory(
            atPath: installDir, withIntermediateDirectories: true)
        let socketPath = (installDir as NSString)
            .appendingPathComponent("panel.sock")
        listener = EventListener(store: store, socketPath: socketPath)
        do {
            try listener?.start()
            nav.listenerError = nil
        } catch {
            FileHandle.standardError.write(Data(
                "stack-nudge-panel: listener failed: \(error)\n".utf8))
            nav.listenerError =
                "Event socket failed to start — agent notifications won't arrive. "
                + "Restart StackNudge to retry. (\(error))"
        }
    }
}
