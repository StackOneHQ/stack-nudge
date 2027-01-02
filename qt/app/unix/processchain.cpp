#include "processchain.h"

#include "processtable.h"

#include <algorithm>

#include <csignal>

#include <unistd.h>

namespace {

// A client of it has the tty it's shown on.
bool isTmuxServer(const ProcessTable::Process &process)
{
    return process.name.startsWith("tmux") && process.tty.isEmpty();
}

// From what it told the programs in its pane. Some can't be asked: macOS hides
// its own shells' variables, and pi writes over its.
QString tmuxSocket(const QList<quint32> &pids)
{
    for (const quint32 pid : pids) {
        const QString value = pid == quint32(getpid()) ? qEnvironmentVariable("TMUX") : ProcessTable::variable(pid, "TMUX");
        // "socket,server's pid,session"
        if (const QString socket = value.section(u',', 0, 0); !socket.isEmpty())
            return socket;
    }
    return QString("%1/tmux-%2/default").arg(qEnvironmentVariable("TMUX_TMPDIR", "/tmp")).arg(getuid());
}

TerminalProcesses terminalOf(quint32 current, const QHash<quint32, ProcessTable::Process> &processes)
{
    TerminalProcesses found;
    QList<quint32> seen;
    while (current > 1 && processes.contains(current) && !seen.contains(current)) {
        const ProcessTable::Process process = processes[current];
        if (ProcessTable::isTerminal(current, process)) {
            found.terminal = current;
            break;
        }
        if (isTmuxServer(process)) {
            found.tmux = tmuxSocket(seen);
            break;
        }
        seen.append(current);
        // An agent may run its hooks without the tty it has itself.
        if (found.tty.isEmpty())
            found.tty = process.tty;
        found.tab = current;
        current = process.parent;
    }
    return found;
}

}

TerminalProcesses findTerminalProcesses(quint32 pid)
{
    return terminalOf(pid ? pid : quint32(getpid()), ProcessTable::all());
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
            found.append({pid, arguments, ProcessTable::folder(pid), terminalOf(pid, processes)});
    }
    return found;
}

void endProcess(quint32 pid)
{
    if (pid > 1)
        kill(pid_t(pid), SIGTERM);
}
