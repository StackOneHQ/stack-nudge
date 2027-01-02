#include "terminalfocus.h"

#include "apppath.h"
#include "processchain.h"
#include "processtable.h"
#include "tmux.h"

#include <QCoreApplication>
#include <QProcess>
#include <QTimer>

#import <AppKit/AppKit.h>

#include <optional>

namespace {

// Terminal and iTerm can say which tab has a tty. The tty reaches a script as
// an argument, never as part of it. The window comes last, as they're numbered
// from the front and moving one changes which the others are.
constexpr char selectInTerminal[] = R"(
on run argv
    tell application "Terminal"
        repeat with w in windows
            repeat with t in tabs of w
                try
                    if tty of t is (item 1 of argv) then
                        set selected of t to true
                        set miniaturized of w to false
                        set index of w to 1
                        activate
                        return "found"
                    end if
                end try
            end repeat
        end repeat
    end tell
end run)";

constexpr char selectInITerm[] = R"(
on run argv
    tell application "iTerm2"
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    try
                        if tty of s is (item 1 of argv) then
                            tell s to select
                            tell t to select
                            select w
                            activate
                            return "found"
                        end if
                    end try
                end repeat
            end repeat
        end repeat
    end tell
end run)";

// With `tmux -CC` iTerm shows each pane as a session of its own, which has a pane
// number and no tty. The one tmux was started in is its "gateway". Another
// server's pane can have the same number, and then it could be either.
constexpr char selectPaneInITerm[] = R"(
on run argv
    tell application "iTerm2"
        set matches to {}
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    try
                        tell s to set pane to (get variable named "tmuxWindowPane") as text
                        tell s to set role to (get variable named "tmuxRole") as text
                        if pane is (item 1 of argv) and role is not "gateway" then set end of matches to {w, t, s}
                    end try
                end repeat
            end repeat
        end repeat
        if (count of matches) is 1 then
            set {w, t, s} to item 1 of matches
            tell s to select
            tell t to select
            select w
            activate
            return "found"
        end if
    end tell
end run)";

// Whether that pane is the one in front, and no other server's has its number.
// Going through them all takes a while, so only when it may be.
constexpr char isPaneInFrontOfITerm[] = R"(
on run argv
    tell application "iTerm2"
        tell current session of current window to set pane to (get variable named "tmuxWindowPane") as text
        if pane is not (item 1 of argv) then return "no"
        set found to 0
        repeat with w in windows
            repeat with t in tabs of w
                repeat with s in sessions of t
                    try
                        tell s to set pane to (get variable named "tmuxWindowPane") as text
                        tell s to set role to (get variable named "tmuxRole") as text
                        if pane is (item 1 of argv) and role is not "gateway" then set found to found + 1
                    end try
                end repeat
            end repeat
        end repeat
        if found is 1 then return "yes"
    end tell
    return "no"
end run)";

enum class Kind { Terminal, ITerm, Other };

Kind kindOf(const QString &app)
{
    const QString name = app.section(u'/', -1);
    return name == "Terminal.app" ? Kind::Terminal : name.startsWith("iTerm") ? Kind::ITerm : Kind::Other;
}

bool bringForward(const QString &app)
{
    return QProcess::startDetached("/usr/bin/open", {"-a", app});
}

QString appOf(quint32 terminal)
{
    const QString app = appPath(terminal);
    if (!app.isEmpty() || !ProcessTable::program(terminal).section(u'/', -1).startsWith("iTermServer"))
        return app;
    NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.googlecode.iterm2"];
    return running.count ? QString::fromNSString(running.firstObject.bundleURL.path) : QString();
}

// Where an agent is to be seen.
struct Tab
{
    QString app;            // empty when that can't be told
    QString tty;
    QString pane;           // its number, with tmux -CC
};

template<typename Agent>
Tab tabOf(const Agent &agent, const std::optional<Tmux::Pane> &pane)
{
    if (agent.tmux.isEmpty())
        return {appOf(agent.terminalPid), agent.tty, {}};
    if (!pane || !pane->client)
        return {};
    const QString app = appOf(findTerminalProcesses(pane->client->pid).terminal);
    return pane->client->isControl ? Tab{app, {}, pane->id.mid(1)} : Tab{app, pane->client->tty, {}};
}

template<typename Agent>
std::optional<Tmux::Pane> paneOf(const Agent &agent)
{
    return agent.tmux.isEmpty() ? std::nullopt : Tmux::find(agent.tmux, agent.tty);
}

template<typename Agent>
bool focusAgent(const Agent &agent, QObject *context, const std::function<void(bool)> &done)
{
    const std::optional<Tmux::Pane> pane = paneOf(agent);
    if (pane)
        Tmux::show(agent.tmux, *pane);
    const Tab tab = tabOf(agent, pane);
    const QString app = tab.app;
    if (app.isEmpty()) {
        done(false);
        return false;
    }
    const Kind kind = kindOf(app);
    if (kind == Kind::Other || (tab.tty.isEmpty() && tab.pane.isEmpty())) {
        done(bringForward(app));
        return true;
    }
    auto *script = new QProcess(context);
    // Without the tab, or the permission to ask for it, at least the app.
    const auto finish = [script, app, done] {
        const bool found = script->readAllStandardOutput().trimmed() == "found";
        script->disconnect();
        script->deleteLater();
        done(found || bringForward(app));
    };
    QObject::connect(script, &QProcess::finished, context, finish);
    QObject::connect(script, &QProcess::errorOccurred, context, [finish](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            finish();
    });
    script->start("/usr/bin/osascript", {"-e", !tab.pane.isEmpty() ? selectPaneInITerm : kind == Kind::ITerm ? selectInITerm : selectInTerminal,
                                         tab.pane.isEmpty() ? tab.tty : tab.pane});
    // Long, as the first time macOS asks you whether we may.
    QTimer::singleShot(60'000, script, &QProcess::kill);
    return true;
}

// What the app says of the tab in front, or empty when it can't.
QString askOfTab(const char *question, const QStringList &arguments = {})
{
    QProcess script;
    script.start("/usr/bin/osascript", QStringList{"-e", question} + arguments);
    if (!script.waitForFinished(1000)) {
        script.kill();
        script.waitForFinished(200);
        return {};
    }
    return QString::fromUtf8(script.readAllStandardOutput()).trimmed();
}

QString ttyInFront(Kind kind)
{
    return askOfTab(kind == Kind::ITerm ? "tell application \"iTerm2\" to get tty of current session of current window"
                                        : "tell application \"Terminal\" to get tty of selected tab of front window");
}

bool isPaneInFront(const QString &pane)
{
    return askOfTab(isPaneInFrontOfITerm, {pane}) == "yes";
}

}

bool TerminalFocus::focus(const NudgeEvent &event)
{
    return focusAgent(event, qApp, [](bool) {});
}

void TerminalFocus::focus(const AgentSession &session, QObject *context, std::function<void(bool)> done)
{
    focusAgent(session, context, done);
}

bool TerminalFocus::isFocused(const NudgeEvent &event)
{
    const std::optional<Tmux::Pane> pane = paneOf(event);
    const Tab tab = tabOf(event, pane);
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (tab.app.isEmpty() || QString::fromNSString(front.bundleURL.path) != tab.app)
        return false;
    const Kind kind = kindOf(tab.app);
    if (!tab.pane.isEmpty())
        return kind == Kind::ITerm && isPaneInFront(tab.pane);
    if (pane && !pane->isShowing)
        return false;
    return kind == Kind::Other || tab.tty.isEmpty() || ttyInFront(kind) == tab.tty;
}
