#include "terminalfocus.h"

#include "apppath.h"

#include <QCoreApplication>
#include <QProcess>
#include <QTimer>

#import <AppKit/AppKit.h>

namespace {

// Terminal and iTerm can say which tab has a tty. The tty reaches a script as
// an argument, never as part of it.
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
                            select w
                            tell t to select
                            tell s to select
                            activate
                            return "found"
                        end if
                    end try
                end repeat
            end repeat
        end repeat
    end tell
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

void focusTab(quint32 terminal, const QString &tty, QObject *context, const std::function<void(bool)> &done)
{
    const QString app = appPath(terminal);
    if (app.isEmpty()) {
        done(false);
        return;
    }
    const Kind kind = kindOf(app);
    if (kind == Kind::Other || tty.isEmpty()) {
        done(bringForward(app));
        return;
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
    script->start("/usr/bin/osascript", {"-e", kind == Kind::ITerm ? selectInITerm : selectInTerminal, tty});
    // Long, as the first time macOS asks you whether we may.
    QTimer::singleShot(60'000, script, &QProcess::kill);
}

// The tty of the tab in front, or empty when it can't be told.
QString ttyInFront(Kind kind)
{
    QProcess script;
    script.start("/usr/bin/osascript", {"-e", kind == Kind::ITerm
        ? "tell application \"iTerm2\" to get tty of current session of current window"
        : "tell application \"Terminal\" to get tty of selected tab of front window"});
    if (!script.waitForFinished(1000)) {
        script.kill();
        script.waitForFinished(200);
        return {};
    }
    return QString::fromUtf8(script.readAllStandardOutput()).trimmed();
}

}

bool TerminalFocus::focus(const NudgeEvent &event)
{
    if (appPath(event.terminalPid).isEmpty())
        return false;
    focusTab(event.terminalPid, event.tty, qApp, [](bool) {});
    return true;
}

void TerminalFocus::focus(const AgentSession &session, QObject *context, std::function<void(bool)> done)
{
    focusTab(session.terminalPid, session.tty, context, done);
}

bool TerminalFocus::isFocused(const NudgeEvent &event)
{
    const QString app = appPath(event.terminalPid);
    NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (app.isEmpty() || QString::fromNSString(front.bundleURL.path) != app)
        return false;
    const Kind kind = kindOf(app);
    return kind == Kind::Other || event.tty.isEmpty() || ttyInFront(kind) == event.tty;
}
