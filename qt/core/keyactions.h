#pragma once

#include <QString>
#include <Qt>

#include <optional>

// Key routing as pure functions, per the rules in AGENTS.md. Ctrl here is
// what Qt calls it: ⌘ on a Mac.
namespace Keys {

enum class Page { Events, History, Sessions, Usage, Outcomes, PullRequests, Settings, Phrases };

enum class Action {
    // Any page
    Hide, CancelField, PreviousTab, NextTab, OpenSettings,
    MoveUp, MoveDown, JumpFirst, JumpLast,
    Back,               // ← out of a level
    Enter,              // → into one
    Primary,            // the row's main action; on Events, approve or go to the agent
    Swallow,
    // Events
    OpenTerminal,       // go to the agent without approving
    Dismiss,            // deny a waiting prompt, otherwise drop the row
    Snooze5, Snooze15,
    Mute,               // everything on Events, one session on Sessions
    ToggleRead, MarkAllRead,
    History,
    ToggleExpanded, Expand, Collapse,   // the comments behind a row
    ClearFeed,
    // The chips over Events
    FocusChips, LeaveChips, PreviousChip, NextChip, ToggleChip, OnlyChip,
    // History
    FocusFilter, TypeInFilter,
    // Sessions
    Rename, Kill, Resume, NewSession,
    // Usage
    Refresh, CycleWindow, TogglePolling,
    // Phrases
    TogglePhrase, RemovePhrase, AddPhrase,
    // Settings
    StepBack, StepForward,
};

// What has the keyboard besides the page.
struct Focus
{
    bool field = false;         // a text field
    bool fieldEmpty = false;
    bool recording = false;     // a shortcut is being recorded
    bool menu = false;          // a menu is open over the page
};

// Offered every key first, before a text field. nullopt passes it on.
std::optional<Action> global(int key, Qt::KeyboardModifiers modifiers, Focus focus = {});
// Ctrl+1…9 as a tab's index, or -1.
int tabNumber(int key, Qt::KeyboardModifiers modifiers);

// What a key does on a page with no field in use. nullopt leaves it to Qt.
std::optional<Action> events(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
// While the chips over the list have the keyboard, it has none of its own.
std::optional<Action> chips(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
std::optional<Action> history(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, const QString &text);
std::optional<Action> sessions(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
// Panes side by side: the limits, which scroll, then a graph for each agent.
std::optional<Action> usage(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, bool onGraph = false);
// An overview, which scrolls, and → of it the tickets.
std::optional<Action> outcomes(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, bool onTickets);
std::optional<Action> pullRequests(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
std::optional<Action> phrases(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
// A menu takes every key while it's open.
Action menu(int key, Qt::KeyboardModifiers modifiers, bool isRepeat);
// `inRows` is false while the category list has the keyboard.
std::optional<Action> settings(int key, Qt::KeyboardModifiers modifiers, bool isRepeat, bool inRows, bool picking);

}

// A global hotkey in the config's spelling, e.g. "ctrl+alt+n". The macOS names
// parse too (elsewhere cmd is Ctrl, opt is Alt), so a config can be shared.
struct HotkeySpec
{
    Qt::KeyboardModifiers modifiers;
    char16_t key = 0;   // an upper-case letter or a digit

    static std::optional<HotkeySpec> parse(const QString &spec);
    // From a key press, or nullopt when it can't be a global hotkey.
    static std::optional<HotkeySpec> fromKey(int key, Qt::KeyboardModifiers modifiers);
    QString label() const;
    QString spec() const { return label().toLower(); }
};
