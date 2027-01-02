#pragma once

#include <QList>
#include <QStringList>
#include <QtTypes>

// Where a hook's agent is running.
struct TerminalProcesses
{
    quint32 terminal = 0;   // WindowsTerminal.exe, Code.exe, ...; 0 if unknown
    quint32 tab = 0;        // the process the terminal started for the tab
    QString tty = {};       // what says which tab it is, except in Windows
    // In tmux, its server's socket. The tty is then its pane's, and the
    // terminal unknown: whichever shows that pane at the time.
    QString tmux = {};
};

// Walks up from a process, this one by default. Works from WSL too: a Windows
// program started there has the tab's wsl.exe as an ancestor.
TerminalProcesses findTerminalProcesses(quint32 pid = 0);

// Whether it's a terminal or an editor with one, or has one of `others` as its
// program.
bool isTerminalProcess(quint32 pid, const QStringList &others = {});

// A running process whose program has one of `names`, e.g. "claude.exe". Only
// our own user's, since the details of anyone else's can't be read.
struct AgentProcess
{
    quint32 pid = 0;
    QStringList arguments;
    QString folder;
    TerminalProcesses terminal = {};
};
QList<AgentProcess> processesNamed(const QStringList &names);

// Asks it to, where there's a way to ask. Windows has none.
void endProcess(quint32 pid);
