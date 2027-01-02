#include "processchain.h"

#include <QHash>
#include <QSet>
#include <QString>

#include <windows.h>
#include <shellapi.h>
#include <tlhelp32.h>
#include <winternl.h>

namespace {

struct Process
{
    DWORD parent;
    QString name;
};

QHash<DWORD, Process> snapshot()
{
    QHash<DWORD, Process> processes;
    const HANDLE handle = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (handle == INVALID_HANDLE_VALUE)
        return processes;
    PROCESSENTRY32W entry{};
    entry.dwSize = sizeof(entry);
    for (BOOL more = Process32FirstW(handle, &entry); more; more = Process32NextW(handle, &entry))
        processes.insert(entry.th32ProcessID,
                         {entry.th32ParentProcessID, QString::fromWCharArray(entry.szExeFile).toLower()});
    CloseHandle(handle);
    return processes;
}

quint64 startTime(DWORD pid)
{
    const HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process)
        return 0;
    FILETIME created{}, exited{}, kernel{}, user{};
    const BOOL ok = GetProcessTimes(process, &created, &exited, &kernel, &user);
    CloseHandle(process);
    return ok ? (quint64(created.dwHighDateTime) << 32 | created.dwLowDateTime) : 0;
}

bool isTerminal(const QString &name)
{
    static const QSet<QString> names{
        QStringLiteral("windowsterminal.exe"), QStringLiteral("windowsterminalpreview.exe"),
        QStringLiteral("code.exe"), QStringLiteral("code - insiders.exe"), QStringLiteral("cursor.exe"),
        QStringLiteral("zed.exe"), QStringLiteral("wezterm-gui.exe"), QStringLiteral("alacritty.exe"),
        QStringLiteral("mintty.exe"), QStringLiteral("warp.exe"), QStringLiteral("hyper.exe"),
    };
    return names.contains(name);
}

QString readString(HANDLE process, const UNICODE_STRING &remote)
{
    QString text(remote.Length / 2, Qt::Uninitialized);
    return ReadProcessMemory(process, remote.Buffer, text.data(), remote.Length, nullptr) ? text : QString();
}

// Windows has no call for another process's folder, so both come from its
// parameter block. The folder's place in it isn't in the headers, but has been
// the same in every 64-bit Windows.
bool readDetails(DWORD pid, AgentProcess &found)
{
    const HANDLE process = OpenProcess(PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, FALSE, pid);
    if (!process)
        return false;
    PROCESS_BASIC_INFORMATION basic{};
    PEB peb{};
    RTL_USER_PROCESS_PARAMETERS parameters{};
    UNICODE_STRING folder{};
    const bool ok = NtQueryInformationProcess(process, ProcessBasicInformation, &basic, sizeof(basic), nullptr) >= 0
        && ReadProcessMemory(process, basic.PebBaseAddress, &peb, sizeof(peb), nullptr)
        && ReadProcessMemory(process, peb.ProcessParameters, &parameters, sizeof(parameters), nullptr)
        && ReadProcessMemory(process, reinterpret_cast<const char *>(peb.ProcessParameters) + 0x38,
                             &folder, sizeof(folder), nullptr);
    if (ok) {
        const QString line = readString(process, parameters.CommandLine);
        int count = 0;
        if (wchar_t **arguments = CommandLineToArgvW(reinterpret_cast<const wchar_t *>(line.utf16()), &count)) {
            for (int i = 0; i < count; ++i)
                found.arguments.append(QString::fromWCharArray(arguments[i]));
            LocalFree(arguments);
        }
        found.folder = readString(process, folder);
        if (found.folder.size() > 3 && found.folder.endsWith(u'\\'))
            found.folder.chop(1);
    }
    CloseHandle(process);
    return ok;
}

TerminalProcesses terminalOf(DWORD child, const QHash<DWORD, Process> &processes)
{
    QSet<DWORD> seen;
    while (processes.contains(child) && !seen.contains(child)) {
        seen.insert(child);
        const DWORD parent = processes[child].parent;
        // Windows never clears a dead parent's pid and does reuse it, so a
        // "parent" younger than its child is somebody else.
        const quint64 parentStart = startTime(parent);
        const bool gone = !processes.contains(parent) || (parentStart && parentStart > startTime(child));
        if (gone || processes[parent].name == QLatin1String("explorer.exe"))
            return {0, child};
        if (isTerminal(processes[parent].name))
            return {parent, child};
        child = parent;
    }
    return {};
}

}

QList<AgentProcess> processesNamed(const QStringList &names)
{
    QList<AgentProcess> result;
    const auto processes = snapshot();
    for (auto it = processes.cbegin(); it != processes.cend(); ++it) {
        AgentProcess found{quint32(it.key()), {}, {}};
        if (names.contains(it->name) && readDetails(it.key(), found)) {
            found.terminal = terminalOf(it.key(), processes);
            result.append(found);
        }
    }
    return result;
}

TerminalProcesses findTerminalProcesses(quint32 pid)
{
    return terminalOf(pid ? pid : GetCurrentProcessId(), snapshot());
}

bool isTerminalProcess(quint32 pid, const QStringList &others)
{
    const QString name = snapshot().value(pid).name;
    return isTerminal(name) || others.contains(name);
}

void endProcess(quint32 pid)
{
    if (const HANDLE process = OpenProcess(PROCESS_TERMINATE, FALSE, pid)) {
        TerminateProcess(process, 1);
        CloseHandle(process);
    }
}
