#include "processchain.h"

#include "processtable.h"

#include <QSet>

#include <algorithm>

#include <csignal>

#include <unistd.h>

TerminalProcesses findTerminalProcesses(quint32 pid)
{
    const auto processes = ProcessTable::all();
    TerminalProcesses found;
    quint32 current = pid ? pid : quint32(getpid());
    QSet<quint32> seen;
    while (current > 1 && processes.contains(current) && !seen.contains(current)) {
        seen.insert(current);
        const ProcessTable::Process &process = processes[current];
        if (ProcessTable::isTerminal(current, process)) {
            found.terminal = current;
            break;
        }
        // An agent may run its hooks without the tty it has itself.
        if (found.tty.isEmpty())
            found.tty = process.tty;
        found.tab = current;
        current = process.parent;
    }
    return found;
}

bool isTerminalProcess(quint32 pid, const QStringList &others)
{
    const auto processes = ProcessTable::all();
    return processes.contains(pid) && (ProcessTable::isTerminal(pid, processes[pid]) || others.contains(processes[pid].name));
}

QList<AgentProcess> processesNamed(const QStringList &names)
{
    const auto processes = ProcessTable::all();
    QList<quint32> pids = processes.keys();
    // A program started by another comes after it.
    std::sort(pids.begin(), pids.end());
    QList<AgentProcess> found;
    for (const quint32 pid : std::as_const(pids)) {
        const ProcessTable::Process &process = processes[pid];
        // Without one it's part of something else, not a session.
        if (!process.isOurs || process.tty.isEmpty())
            continue;
        const QStringList arguments = ProcessTable::arguments(pid);
        // Claude Code's own program is called after its version.
        if (names.contains(process.name) || names.contains(arguments.value(0).section(u'/', -1)))
            found.append({pid, arguments, ProcessTable::folder(pid)});
    }
    return found;
}

void endProcess(quint32 pid)
{
    if (pid > 1)
        kill(pid_t(pid), SIGTERM);
}
