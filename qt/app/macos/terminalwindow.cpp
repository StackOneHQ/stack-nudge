#include "terminalwindow.h"

#include "config.h"
#include "sessionlaunch.h"

#include <QFileInfo>
#include <QProcess>

#include <algorithm>

namespace {

// What they're sent arrives as arguments, never as part of the script.
constexpr char ghosttyScript[] = R"(
on run argv
    tell application "Ghostty"
        activate
        set cfg to new surface configuration from {initial working directory:(item 1 of argv), initial input:(item 2 of argv) & linefeed}
        new window with configuration cfg
    end tell
end run)";

constexpr char itermScript[] = R"(
on run argv
    tell application "iTerm2"
        activate
        set w to (create window with default profile)
        tell current session of w to write text (item 1 of argv)
    end tell
end run)";

constexpr char terminalScript[] = R"(
on run argv
    tell application "Terminal"
        activate
        do script (item 1 of argv)
    end tell
end run)";

// Terminal and iTerm get the folder typed into a shell. Quoted, sh and zsh take
// it as it is, but fish reads \ and ' as escapes, and a control character could
// end the line early.
bool isTypable(const QString &folder)
{
    return std::none_of(folder.cbegin(), folder.cend(),
                        [](QChar c) { return c == u'\'' || c == u'\\' || c.category() == QChar::Other_Control; });
}

}

bool openTerminalWindow(const RecentSession &session)
{
    // The id has been checked to be one.
    const QString claude = session.id.isEmpty() ? QStringLiteral("claude") : "claude --resume " + session.id;
    QString terminal = Config::load().text("STACKNUDGE_SESSION_TERMINAL").toLower();
    if (terminal.isEmpty() && QFileInfo::exists("/Applications/Ghostty.app"))
        terminal = "ghostty";
    if (terminal == "ghostty")
        return QProcess::startDetached("/usr/bin/osascript", {"-e", ghosttyScript, session.folder, claude});
    if (!isTypable(session.folder))
        return false;
    return QProcess::startDetached("/usr/bin/osascript", {"-e", terminal == "iterm" ? itermScript : terminalScript,
                                                          QString("cd '%1' && %2").arg(session.folder, claude)});
}
