import AppKit
import SwiftUI
import XCTest

@testable import StackNudgePanelCore

// The Events bar carries more hints than any other page, and #164 pushed it past
// the panel width — FooterHint is .fixedSize() inside a trailing-aligned row, so
// there was no shrink path and the leading hints ran off the panel. These pin the
// two halves of the fix: the shed decision itself, and the hint set the Events
// tab declares (including which entries are the sheddable ones).
final class ShedToFitLayoutTests: XCTestCase {

    // Hints 0…n-1 each 100pt wide, so widths in the assertions read as counts.
    // The shed order comes from the production comparator rather than a copy of
    // it — restating the rule here meant these passed whatever makeCache did.
    private func cache(_ shedOrders: [Int?], width: CGFloat = 100) -> ShedToFitLayout.Cache {
        ShedToFitLayout.Cache(
            sizes: shedOrders.map { _ in CGSize(width: width, height: 20) },
            shedOrder: ShedToFitLayout.shedSequence(of: shedOrders.map { $0 ?? .max }))
    }

    func test_shedSequence_lowestFirst_tiesTrailingMost() {
        XCTAssertEqual(ShedToFitLayout.shedSequence(of: [.max, 0, 1, .max]), [1, 2, 3, 0])
        // All unannotated: rightmost goes first, so the leading primary action
        // is the last thing standing.
        XCTAssertEqual(ShedToFitLayout.shedSequence(of: [.max, .max, .max]), [2, 1, 0])
        XCTAssertEqual(ShedToFitLayout.shedSequence(of: []), [])
    }

    func test_everythingFits_nothingIsShed() {
        let actual = ShedToFitLayout.keptIndices(width: 500, cache: cache([nil, 0, 1, nil]))
        XCTAssertEqual(actual, [0, 1, 2, 3])
    }

    func test_exactFit_nothingIsShed() {
        let actual = ShedToFitLayout.keptIndices(width: 400, cache: cache([nil, 0, 1, nil]))
        XCTAssertEqual(actual, [0, 1, 2, 3])
    }

    func test_shedsLowestOrderFirst() {
        // Room for three of four: index 1 (order 0) goes before index 2 (order 1).
        let actual = ShedToFitLayout.keptIndices(width: 300, cache: cache([nil, 0, 1, nil]))
        XCTAssertEqual(actual, [0, 2, 3])
    }

    func test_shedsInAscendingOrder_thenStops() {
        let actual = ShedToFitLayout.keptIndices(width: 200, cache: cache([nil, 0, 1, nil]))
        XCTAssertEqual(actual, [0, 3])
    }

    func test_unannotatedHintsShedTrailingMostFirst() {
        // Nothing is annotated, so the bar gives up its rightmost hint rather
        // than the leading primary action.
        let actual = ShedToFitLayout.keptIndices(width: 200, cache: cache([nil, nil, nil]))
        XCTAssertEqual(actual, [0, 1])
    }

    func test_neverEmptiesTheBar() {
        // A truncated hint still tells the user something; an empty bar doesn't.
        let actual = ShedToFitLayout.keptIndices(width: 0, cache: cache([nil, 0, 1]))
        XCTAssertEqual(actual.count, 1)
    }

    func test_singleHint_isKeptEvenWhenItCannotFit() {
        let actual = ShedToFitLayout.keptIndices(width: 10, cache: cache([nil]))
        XCTAssertEqual(actual, [0])
    }

    func test_widthsAreSummedFromMeasuredSizes_notHintCount() {
        // One wide hint and two narrow ones: shedding the wide one alone is
        // enough, so the narrow pair both survive.
        let sizes = [CGSize(width: 300, height: 20),
                     CGSize(width: 40, height: 20),
                     CGSize(width: 40, height: 20)]
        let cache = ShedToFitLayout.Cache(sizes: sizes, shedOrder: [0, 2, 1])
        XCTAssertEqual(ShedToFitLayout.keptIndices(width: 100, cache: cache), [1, 2])
    }
}

// The one hop in the shed mechanism that rests on SwiftUI rather than
// arithmetic: a spec's shedOrder has to survive FooterHintRow applying
// .footerShedOrder() inside its own body and arrive at the parent Layout. If it
// ever stops arriving, every hint reads .max and shedding quietly degrades to
// trailing-most-first — the bar still fits and the layout still looks right,
// you just lose the wrong hint. Nothing else here would notice.
@MainActor
final class FooterShedOrderPropagationTests: XCTestCase {

    // Reads the annotation back off a real layout pass.
    private struct Probe: Layout {
        let sink: ([Int]) -> Void

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            sink(subviews.map { $0[FooterShedOrderKey.self] })
            return CGSize(width: 100, height: 20)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize,
                           subviews: Subviews, cache: inout ()) {}
    }

    func test_shedOrderReachesTheLayoutThroughFooterHintRow() {
        // NSHostingView needs the shared app to exist; harmless if it already does.
        _ = NSApplication.shared
        var captured: [Int] = []
        let host = NSHostingView(rootView: Probe(sink: { captured = $0 }) {
            FooterHintRow(spec: FooterHintSpec(label: "first", keys: ["1"], shedOrder: 7))
            FooterHintRow(spec: FooterHintSpec(label: "second", keys: ["2"]))
            FooterHintRow(spec: FooterHintSpec(label: "third", keys: ["3"], shedOrder: 2))
        })
        _ = host.fittingSize   // forces the layout pass

        XCTAssertEqual(captured, [7, .max, 2])
        // And the rule the layout applies to them: 2 goes first, then 7, then
        // the unannotated one.
        XCTAssertEqual(ShedToFitLayout.shedSequence(of: captured), [2, 0, 1])
    }
}

// The bar the Events tab declares, per pane and per selection state.
final class EventsFooterHintsTests: XCTestCase {

    private func hints(pane: EventsPane = .live,
                       filterFocused: Bool = false,
                       liveQueueEmpty: Bool = false,
                       primaryAction: String? = "Open editor",
                       dismissLabel: String = "Dismiss",
                       snoozeEnabled: Bool = false,
                       muted: Bool = false) -> [FooterHintSpec] {
        PanelContentView.eventsFooterHints(
            pane: pane, filterFocused: filterFocused,
            liveQueueEmpty: liveQueueEmpty, primaryAction: primaryAction,
            dismissLabel: dismissLabel, snoozeEnabled: snoozeEnabled, muted: muted)
    }

    func test_liveQueue_advertisesHistoryOnH() {
        XCTAssertEqual(hints().first(where: { $0.label == "History" })?.keys, ["H"])
        XCTAssertEqual(hints(liveQueueEmpty: true).first(where: { $0.label == "History" })?.keys, ["H"])
    }

    func test_liveQueue_selectCarriesBothArrowShortcuts() {
        // ⌘↑↓ rides along on Select rather than paying for a "Top/Bottom" label
        // of its own — that label was the width this bar couldn't afford, and
        // shedding the hint instead would have hidden an existing shortcut at
        // the default panel width to make room for the new History one.
        XCTAssertEqual(hints().first(where: { $0.label == "Select" })?.keys, ["↑↓", "⌘↑↓"])
        XCTAssertFalse(hints().contains { $0.label == "Top/Bottom" })
    }

    func test_onlySnoozeIsSheddable() {
        let sheddable = hints().filter { $0.shedOrder != nil }
        XCTAssertEqual(sheddable.map(\.label), ["Snooze"])
        XCTAssertEqual(sheddable.map(\.shedOrder), [0])
    }

    func test_actionsAndShortcutsAreNeverSheddable() {
        let unsheddable = hints().filter { $0.shedOrder == nil }.map(\.label)
        XCTAssertEqual(unsheddable, ["Open editor", "Select", "Dismiss", "Mute", "History"])
    }

    func test_primaryActionIsFirstAndMarkedPrimary() {
        let actual = hints(primaryAction: "Approve")
        XCTAssertEqual(actual.first?.label, "Approve")
        XCTAssertTrue(actual.first?.primary == true)
    }

    func test_noSelection_dropsThePrimaryAction() {
        let actual = hints(primaryAction: nil)
        XCTAssertEqual(actual.first?.label, "Select")
        XCTAssertFalse(actual.contains { $0.primary })
    }

    func test_mutedSwapsMuteForResume() {
        XCTAssertTrue(hints(muted: true).contains { $0.label == "Resume" && $0.keys == ["M"] })
        XCTAssertFalse(hints(muted: true).contains { $0.label == "Mute" })
    }

    func test_snoozeIsDimmedWhenTheRowIsNotSnoozable() {
        XCTAssertTrue(hints(snoozeEnabled: false).first { $0.label == "Snooze" }?.dimmed == true)
        XCTAssertTrue(hints(snoozeEnabled: true).first { $0.label == "Snooze" }?.dimmed == false)
    }

    func test_emptyQueue_keepsMuteAndHistory() {
        let actual = hints(liveQueueEmpty: true).map(\.label)
        XCTAssertEqual(actual, ["Mute", "History"])
    }

    // PageFooter adds "Hide Esc" to every bar itself, so no page lists it.
    func test_noPaneListsEscape() {
        for pane in [EventsPane.live, .history] {
            for focused in [false, true] {
                XCTAssertFalse(hints(pane: pane, filterFocused: focused)
                    .contains { $0.keys.contains("Esc") })
            }
        }
        XCTAssertFalse(hints(liveQueueEmpty: true).contains { $0.keys.contains("Esc") })
    }

    func test_historyUnfocused_advertisesRowNavigationFilterAndBack() {
        let actual = hints(pane: .history)
        XCTAssertEqual(actual.map(\.label), ["Select", "Filter", "Back"])
        XCTAssertEqual(actual[0].keys, ["↑↓", "⌘↑↓"])
        XCTAssertEqual(actual[1].keys, ["/"])
        XCTAssertEqual(actual[2].keys, ["←"])
    }

    // ⏎ is offered only while the selected row's session is still running.
    func test_historyRowWithALiveSession_leadsWithFocus() {
        let actual = PanelContentView.eventsFooterHints(
            pane: .history, filterFocused: false, liveQueueEmpty: false,
            primaryAction: nil, dismissLabel: "Dismiss", snoozeEnabled: false, muted: false,
            historyCanFocus: true)
        XCTAssertEqual(actual.map(\.label), ["Focus", "Select", "Filter", "Back"])
        XCTAssertEqual(actual[0].keys, ["⏎"])
        XCTAssertTrue(actual[0].primary)
    }

    func test_historyFocused_offersReturnToTheRows() {
        // The field editor consumes ← and ↑↓ as caret moves once it has focus,
        // so advertising them there would be a lie. ⏎ hands the keyboard back to
        // the rows without clearing the filter.
        let actual = hints(pane: .history, filterFocused: true)
        XCTAssertEqual(actual.map(\.label), ["Rows"])
        XCTAssertEqual(actual[0].keys, ["⏎"])
    }
}

// Where each keystroke goes in the history pane. Raw virtual key codes, since
// the panel's KeyCode table is private: 53 Esc, 123 ←, 124 →, 44 /, 0 "a".
final class HistoryKeyActionTests: XCTestCase {

    private func action(_ keyCode: UInt16,
                        _ characters: String? = nil) -> PanelController.HistoryKeyAction {
        PanelController.historyKeyAction(keyCode: keyCode, characters: characters)
    }

    // ← is the way back to the live queue, as on every page with a level
    // above it. → is swallowed rather than reaching the filter: the arrows'
    // private-use codepoints once got seeded into it as invisible junk.
    func test_leftStepsBackAndRightIsSwallowed() {
        XCTAssertEqual(action(123, "\u{F702}"), .back)
        XCTAssertEqual(action(124, "\u{F703}"), .swallow)
    }

    // Esc hides the panel before this table is consulted (globalKeyAction), so
    // it never reaches here; if it did, it must not seed the filter.
    func test_escapeIsNotTheWayBack() {
        XCTAssertEqual(action(53, "\u{1B}"), .swallow)
    }

    func test_verticalArrowsMoveTheRowSelection() {
        XCTAssertEqual(action(126, "\u{F700}"), .moveSelection(-1))
        XCTAssertEqual(action(125, "\u{F701}"), .moveSelection(1))
    }

    // 36 ⏎, 76 keypad enter.
    func test_returnFocusesTheRowsSession() {
        XCTAssertEqual(action(36, "\r"), .focusSession)
        XCTAssertEqual(action(76, "\u{3}"), .focusSession)
    }

    func test_slashFocusesTheFilterWithoutTypingIntoIt() {
        XCTAssertEqual(action(44, "/"), .focusFilter)
    }

    func test_printableCharacterSeedsTheFilter() {
        XCTAssertEqual(action(0, "a"), .appendToFilter("a"))
        XCTAssertEqual(action(0, "É"), .appendToFilter("É"))
    }

    func test_navigationKeysAreSwallowedRatherThanSeeded() {
        // Key code 0 here: these are the private-use characters arriving under
        // some *other* key code, which must never be seeded into the filter.
        for scalar in [0xF700, 0xF701, 0xF704, 0xF729, 0xF72C] {
            XCTAssertEqual(action(0, String(UnicodeScalar(scalar)!)), .swallow,
                           "expected U+\(String(scalar, radix: 16)) to be swallowed")
        }
    }

    func test_noCharactersIsSwallowed() {
        XCTAssertEqual(action(0, nil), .swallow)
    }
}

// Moving the selection over the rows the history pane is actually showing.
@MainActor
final class HistorySelectionTests: XCTestCase {

    private func record(_ message: String, at: TimeInterval) -> EventRecord {
        EventRecord(at: Date(timeIntervalSince1970: at), agent: "claude", kind: "stop",
                    title: "Done", message: message, project: "/work/stack-nudge", session: nil)
    }

    private func nav(_ messages: [String], query: String = "") -> PanelNav {
        let nav = PanelNav()
        nav.historyRecords = messages.enumerated().map { record($1, at: TimeInterval($0)) }
        nav.historyQuery = query
        return nav
    }

    func test_fromNoSelection_eitherDirectionLandsOnTheNewestRow() {
        // Not "index 0 then step": that made the first ↓ skip the top row.
        for delta in [1, -1] {
            let subject = nav(["one", "two", "three"])
            subject.moveHistorySelection(delta)
            XCTAssertEqual(subject.historySelectedID, subject.filteredHistory.first?.id,
                           "delta \(delta) should land on the newest row")
        }
    }

    func test_movesOneRowAtATime() {
        let subject = nav(["one", "two", "three"])
        subject.historySelectedID = subject.filteredHistory[0].id
        subject.moveHistorySelection(1)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory[1].id)
        subject.moveHistorySelection(-1)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory[0].id)
    }

    func test_clampsAtBothEndsRatherThanWrapping() {
        let subject = nav(["one", "two"])
        subject.historySelectedID = subject.filteredHistory[0].id
        subject.moveHistorySelection(-1)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory[0].id)
        subject.moveHistorySelection(1)
        subject.moveHistorySelection(1)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory[1].id)
    }

    func test_jumpsToFirstAndLast() {
        let subject = nav(["one", "two", "three"])
        subject.jumpHistorySelection(toLast: true)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory.last?.id)
        subject.jumpHistorySelection(toLast: false)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory.first?.id)
    }

    func test_movesOverTheFilteredRowsOnly() {
        // ⌘↓ has to land on the last *visible* row, not the last recorded one.
        let subject = nav(["alpha", "beta", "alpha again"], query: "alpha")
        XCTAssertEqual(subject.filteredHistory.count, 2)
        subject.jumpHistorySelection(toLast: true)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory[1].id)
        XCTAssertFalse(subject.filteredHistory.contains { $0.record.message == "beta" })
    }

    func test_aSelectionTheFilterDroppedRestartsFromTheTop() {
        let subject = nav(["alpha", "beta"])
        subject.historySelectedID = subject.filteredHistory.first { $0.record.message == "beta" }?.id
        subject.historyQuery = "alpha"
        subject.moveHistorySelection(1)
        XCTAssertEqual(subject.historySelectedID, subject.filteredHistory.first?.id)
    }

    func test_emptyListIsANoOp() {
        let subject = nav([])
        subject.moveHistorySelection(1)
        subject.jumpHistorySelection(toLast: true)
        XCTAssertNil(subject.historySelectedID)
    }

    // The rows are kept between redraws, so each change that can alter them
    // has to drop them.
    func test_aNewRecordShowsUpInTheKeptRows() {
        let subject = nav(["one"])
        XCTAssertEqual(subject.filteredHistory.map(\.record.message), ["one"])
        subject.historyRecords.insert(record("two", at: 10), at: 0)
        XCTAssertEqual(subject.filteredHistory.map(\.record.message), ["two", "one"])
    }

    func test_changingTheQueryRefiltersTheKeptRows() {
        let subject = nav(["alpha", "beta"])
        XCTAssertEqual(subject.filteredHistory.count, 2)
        subject.historyQuery = "beta"
        XCTAssertEqual(subject.filteredHistory.map(\.record.message), ["beta"])
        subject.historyQuery = ""
        XCTAssertEqual(subject.filteredHistory.count, 2)
    }

    func test_eachRowCarriesItsRecordsID() {
        let subject = nav(["one", "two"])
        XCTAssertEqual(subject.filteredHistory.map(\.id), subject.historyRecords.map(\.id))
    }

    func test_theSelectedRecordIsOnlyARowThePaneShows() {
        // ⏎ and the Focus hint act on what's on screen.
        let subject = nav(["alpha", "beta"])
        subject.historySelectedID = subject.filteredHistory.first { $0.record.message == "beta" }?.id
        XCTAssertEqual(subject.selectedHistoryRecord?.message, "beta")
        subject.historyQuery = "alpha"
        XCTAssertNil(subject.selectedHistoryRecord)
    }
}

// Which keystrokes start filtering history rather than being swallowed.
final class HistoryFilterInputTests: XCTestCase {

    func test_acceptsVisibleCharacters() {
        for input in ["a", "Z", "7", "-", "/", "_", ".", "é", "日"] {
            XCTAssertTrue(PanelController.isFilterInput(input), "expected \(input) to filter")
        }
    }

    func test_rejectsControlCharacters() {
        for input in ["\u{1B}", "\u{7F}", "\r", "\n", "\t"] {
            XCTAssertFalse(PanelController.isFilterInput(input), "expected \(input) to be ignored")
        }
    }

    func test_rejectsAppKitFunctionKeys() {
        // AppKit reports these as private-use codepoints, which are neither
        // control characters nor illegal ones. Accepting them put an invisible
        // U+F703 in the filter on a → key repeat and stole the field's focus,
        // which is what broke ← as the way back to the live queue.
        let names = ["up": 0xF700, "down": 0xF701, "left": 0xF702, "right": 0xF703,
                     "F1": 0xF704, "home": 0xF729, "pageUp": 0xF72C]
        for (name, scalar) in names {
            let input = String(UnicodeScalar(scalar)!)
            XCTAssertFalse(PanelController.isFilterInput(input), "expected \(name) to be ignored")
        }
    }

    func test_acceptsSpaceSoMultiWordFiltersWork() {
        XCTAssertTrue(PanelController.isFilterInput(" "))
    }

    func test_rejectsEmptyAndMultiCharacterInput() {
        XCTAssertFalse(PanelController.isFilterInput(""))
        XCTAssertFalse(PanelController.isFilterInput("ab"))
    }
}

// ⌘R on an extension tab. Raw virtual key codes: 15 is "r".
//
// This exists because the branch was unreachable and nothing could see it. It
// was written after the handler's `guard plain else { return false }`, so ⌘
// returned before it, while its own comment said it came first and the footer
// advertised the key. A pure predicate is the only part of that a test can
// hold on to.
final class ExtensionTabForceRefreshTests: XCTestCase {

    private func isForceRefresh(_ keyCode: UInt16,
                                _ modifiers: NSEvent.ModifierFlags,
                                isRepeat: Bool = false) -> Bool {
        PanelController.isForceRefresh(keyCode: keyCode, modifiers: modifiers,
                                       isRepeat: isRepeat)
    }

    func test_commandRRefreshes() {
        XCTAssertTrue(isForceRefresh(15, [.command]))
    }

    // The combination has to be exactly ⌘ — a stray ⌥ or ⇧ is a different
    // shortcut and must not be swallowed as this one.
    func test_otherModifierCombinationsAreNotIt() {
        XCTAssertFalse(isForceRefresh(15, []))
        XCTAssertFalse(isForceRefresh(15, [.command, .shift]))
        XCTAssertFalse(isForceRefresh(15, [.command, .option]))
        XCTAssertFalse(isForceRefresh(15, [.control]))
    }

    // A plain R belongs to the extension: documents bind single letters, and
    // the Derby's own "Sync now" is one.
    func test_plainRIsLeftToTheExtension() {
        XCTAssertFalse(isForceRefresh(15, []))
    }

    func test_otherKeysWithCommandAreNotIt() {
        for code in [UInt16(0), 8, 36, 53, 126] {
            XCTAssertFalse(isForceRefresh(code, [.command]), "\(code)")
        }
    }

    // Holding it would otherwise issue one spawn per event, which is the rate
    // problem the floor exists to prevent, arriving by another door.
    func test_autorepeatIsNotIt() {
        XCTAssertFalse(isForceRefresh(15, [.command], isRepeat: true))
    }
}

// Where each keystroke goes on the extensions browser. Raw virtual key codes,
// since the panel's KeyCode table is private: 53 Esc, 44 /, 126/125 ↑↓,
// 36 Return, 15 "r", 123/124 ←→, 49 Space.
//
// This table exists because the first version of this page's key handling was
// wrong in a way nothing could see. It focused the search field on arrival and
// then made the handler fall through for unrecognised keys so letters could
// "reach SwiftUI" — but a focused field is first responder, and
// FloatingPanel.keyDown only fires for what the first responder declines, so
// letters never reached the handler at all. Nothing needed releasing; all that
// changed was that ↑↓ and ⏎ stopped working while the footer went on
// advertising them.
final class ExtensionsKeyActionTests: XCTestCase {

    private func action(_ keyCode: UInt16,
                        _ characters: String? = nil) -> PanelController.ExtensionsKeyAction {
        PanelController.extensionsKeyAction(keyCode: keyCode, characters: characters)
    }

    // ← leaves; Esc hides the panel before this table is consulted.
    func test_leftStepsBack() {
        XCTAssertEqual(action(123, "\u{F702}"), .back)
        XCTAssertEqual(action(53, "\u{1B}"), .swallow)
    }

    func test_slashHandsOverToTheField() {
        XCTAssertEqual(action(44, "/"), .focusSearch)
    }

    func test_verticalArrowsMoveTheSelection() {
        XCTAssertEqual(action(126, "\u{F700}"), .moveSelection(-1))
        XCTAssertEqual(action(125, "\u{F701}"), .moveSelection(1))
    }

    func test_returnActsOnTheSelectedRow() {
        XCTAssertEqual(action(36, "\r"), .activate)
        XCTAssertEqual(action(76, "\u{3}"), .activate)
    }

    // Type-to-search costs no extra keystroke despite the field not grabbing
    // focus on arrival.
    func test_aPrintableCharacterSeedsTheQuery() {
        XCTAssertEqual(action(15, "r"), .appendToQuery("r"))
        XCTAssertEqual(action(49, " "), .appendToQuery(" "))
        XCTAssertEqual(action(0, "é"), .appendToQuery("é"))
    }

    // AppKit reports arrows and function keys as private-use scalars, which are
    // neither control characters nor illegal ones — a "not a control character"
    // test seeds the query with invisible junk and hands the field focus off
    // the back of it. (← is the way back, covered above.)
    func test_arrowsAndFunctionKeysAreSwallowedRatherThanTyped() {
        XCTAssertEqual(action(124, "\u{F703}"), .swallow)
        XCTAssertEqual(action(122, "\u{F704}"), .swallow)
        XCTAssertEqual(action(48, "\t"), .swallow)
        XCTAssertEqual(action(99, nil), .swallow)
    }

    // Nothing falls through to the tab shortcuts below this branch: they act on
    // a list this page isn't showing.
    func test_everyKeyIsAccountedFor() {
        for code in UInt16(0)...UInt16(130) {
            _ = action(code, nil)
        }
    }
}

// The extensions browser's bar. Its chevron and its Try again are targets now,
// so ⏎ means different things depending on where the ring is, and the bar has to
// say which. One hint per action, with ⏎ added to the selected one.
final class ExtensionsBrowserFooterTests: XCTestCase {

    private func hints(selection: ExtensionCatalog.Target?,
                       activation: String = "Install",
                       updateSelected: Bool = false,
                       hasRows: Bool = true,
                       searching: Bool = false) -> [FooterHintSpec] {
        ExtensionsView.footerHints(selection: selection, activation: activation,
                                   updateSelected: updateSelected, hasRows: hasRows,
                                   searching: searching)
    }

    // A focused search field takes ← for its caret, so Back can't be reached
    // from there until Esc hands the keyboard back.
    func testBackDimsWhileSearching() {
        XCTAssertEqual(hints(selection: nil).first { $0.label == "Back" }?.dimmed, false)
        XCTAssertEqual(hints(selection: nil, searching: true).first { $0.label == "Back" }?.dimmed, true)
    }

    private func labels(_ specs: [FooterHintSpec]) -> [String] { specs.map(\.label) }

    private func keys(_ specs: [FooterHintSpec], _ label: String) -> [String]? {
        specs.first { $0.label == label }?.keys
    }

    func test_onARow_theRowVerbTakesReturn() {
        let specs = hints(selection: .row("derby"), activation: "Settings")
        XCTAssertEqual(labels(specs), ["Back", "Search", "Select", "Settings", "Reload"])
        XCTAssertEqual(keys(specs, "Settings"), ["⏎"])
        XCTAssertEqual(keys(specs, "Reload"), ["⌘R"])
    }

    // The row verb names something the chevron will not do, so it goes rather
    // than sitting there wrong.
    func test_onTheChevron_returnRidesOnBackAndTheRowVerbGoes() {
        let specs = hints(selection: .back, activation: "Install")
        XCTAssertEqual(labels(specs), ["Back", "Search", "Select", "Reload"])
        XCTAssertEqual(keys(specs, "Back"), ["⏎", "←"])
    }

    // Try again and Reload are one action, so the button being selected adds ⏎
    // to the hint that is already there rather than printing a second one.
    func test_onTryAgain_returnRidesOnReload() {
        let specs = hints(selection: .retry)
        XCTAssertEqual(labels(specs), ["Back", "Search", "Select", "Reload"])
        XCTAssertEqual(keys(specs, "Reload"), ["⏎", "⌘R"])
    }

    func test_noLabelIsAdvertisedTwice() {
        for selection: ExtensionCatalog.Target? in [nil, .back, .retry, .row("derby")] {
            let names = labels(hints(selection: selection))
            XCTAssertEqual(Set(names).count, names.count, "duplicate in \(names)")
        }
    }

    // An update pending takes ⏎ for the update, so the row's page needs ⌘⏎ or
    // there is no keyboard route to it at all.
    func test_anUpdatePendingAdvertisesTheRouteToTheRowsPage() {
        let specs = hints(selection: .row("derby"), activation: "Update", updateSelected: true)
        XCTAssertEqual(keys(specs, "Settings"), ["⌘⏎"])
    }

    // Nothing to walk, so the hint dims rather than disappearing: the bar must
    // not reflow as a query filters the list down to nothing.
    func test_selectDimsWhenThereIsNothingToWalk() {
        XCTAssertEqual(hints(selection: .back, hasRows: false)
            .first { $0.label == "Select" }?.dimmed, true)
        XCTAssertEqual(hints(selection: .row("derby"), hasRows: true)
            .first { $0.label == "Select" }?.dimmed, false)
    }
}

final class PullRequestsFooterTests: XCTestCase {
    private func dimmed(signedIn: Bool, loaded: Bool, hasRows: Bool) -> [Bool] {
        PullRequestsView.footerHints(signedIn: signedIn, loaded: loaded, hasRows: hasRows).map(\.dimmed)
    }

    func testHintsAreLiveOnlyWithRows() {
        XCTAssertEqual(dimmed(signedIn: true, loaded: true, hasRows: true), [false, false])
    }

    func testHintsDimWhenSignedOutLoadingOrEmpty() {
        XCTAssertEqual(dimmed(signedIn: false, loaded: true, hasRows: true), [true, true], "signed out")
        XCTAssertEqual(dimmed(signedIn: true, loaded: false, hasRows: false), [true, true], "loading")
        XCTAssertEqual(dimmed(signedIn: true, loaded: true, hasRows: false), [true, true], "empty")
    }

    func testHintsKeepTheirPlace() {
        XCTAssertEqual(PullRequestsView.footerHints(signedIn: false, loaded: false, hasRows: false).map(\.label), ["Select", "Open"])
    }
}
