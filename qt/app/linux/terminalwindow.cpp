#include "terminalwindow.h"

#include "sessionlaunch.h"

#include <QProcess>
#include <QStandardPaths>

bool openTerminalWindow(const RecentSession &session)
{
    // What goes before the command to run.
    struct Terminal { QString program; QStringList before; };
    QList<Terminal> terminals{
        {"xdg-terminal-exec", {}}, {"ptyxis", {"--new-window", "--"}}, {"gnome-terminal", {"--"}}, {"konsole", {"-e"}},
        {"xfce4-terminal", {"-x"}}, {"ghostty", {"-e"}}, {"kitty", {}}, {"alacritty", {"-e"}}, {"wezterm", {"start", "--"}},
        {"foot", {}}, {"x-terminal-emulator", {"-e"}}, {"xterm", {"-e"}}};
    if (const QString own = qEnvironmentVariable("TERMINAL"); !own.isEmpty())
        terminals.prepend({own, {"-e"}});
    // Through your own login shell, which is what puts claude on the PATH. The
    // id has been checked to be one.
    const QString claude = session.id.isEmpty() ? QStringLiteral("claude") : "claude --resume " + session.id;
    const QStringList command{qEnvironmentVariable("SHELL", "/bin/sh"), "-lic", QString("%1; exec \"$SHELL\"").arg(claude)};
    for (const Terminal &terminal : std::as_const(terminals)) {
        if (QStandardPaths::findExecutable(terminal.program).isEmpty())
            continue;
        if (QProcess::startDetached(terminal.program, terminal.before + command, session.folder))
            return true;
    }
    return false;
}
