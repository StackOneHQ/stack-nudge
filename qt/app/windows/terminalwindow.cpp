#include "terminalwindow.h"

#include "sessionlaunch.h"

#include <QProcess>

#include <windows.h>

bool openTerminalWindow(const RecentSession &session)
{
    const QStringList arguments = SessionLaunch::terminalArguments(session.distro, session.folder, session.id);
    if (QProcess::startDetached("wt.exe", arguments))
        return true;
    // No Windows Terminal: the same program in a plain console window.
    QProcess console;
    const qsizetype program = session.distro.isEmpty() ? 4 : 2;
    console.setProgram(arguments[program]);
    console.setArguments(arguments.mid(program + 1));
    if (session.distro.isEmpty())
        console.setWorkingDirectory(session.folder);
    console.setCreateProcessArgumentsModifier(
        [](QProcess::CreateProcessArguments *create) { create->flags |= CREATE_NEW_CONSOLE; });
    return console.startDetached();
}
