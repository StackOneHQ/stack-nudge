#include "processtable.h"

#include "apppath.h"

#include <QSet>

#include <cstring>
#include <vector>

#include <libproc.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

QHash<quint32, ProcessTable::Process> ProcessTable::all()
{
    int query[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t size = 0;
    if (sysctl(query, 3, nullptr, &size, nullptr, 0) != 0)
        return {};
    // More may start before the second call.
    std::vector<kinfo_proc> entries(size / sizeof(kinfo_proc) + 64);
    size = entries.size() * sizeof(kinfo_proc);
    if (sysctl(query, 3, entries.data(), &size, nullptr, 0) != 0)
        return {};
    QHash<quint32, Process> processes;
    for (size_t i = 0; i < size / sizeof(kinfo_proc); ++i) {
        const kinfo_proc &entry = entries[i];
        const char *tty = entry.kp_eproc.e_tdev == NODEV ? nullptr : devname(entry.kp_eproc.e_tdev, S_IFCHR);
        const bool named = tty && std::strncmp(tty, "tty", 3) == 0;
        processes.insert(quint32(entry.kp_proc.p_pid),
                         {quint32(entry.kp_eproc.e_ppid), entry.kp_eproc.e_ucred.cr_uid == getuid(),
                          QString::fromUtf8(entry.kp_proc.p_comm), named ? "/dev/" + QString::fromUtf8(tty) : QString()});
    }
    return processes;
}

QString ProcessTable::program(quint32 pid)
{
    char path[PROC_PIDPATHINFO_MAXSIZE];
    const int length = proc_pidpath(int(pid), path, sizeof path);
    return length > 0 ? QString::fromUtf8(path, length) : QString();
}

// The number of arguments, the program's path, padding, then each argument.
QStringList ProcessTable::arguments(quint32 pid)
{
    int query[] = {CTL_KERN, KERN_PROCARGS2, int(pid)};
    size_t size = 0;
    if (sysctl(query, 3, nullptr, &size, nullptr, 0) != 0 || size <= sizeof(int))
        return {};
    QByteArray block(qsizetype(size), '\0');
    if (sysctl(query, 3, block.data(), &size, nullptr, 0) != 0 || size <= sizeof(int))
        return {};
    block.truncate(qsizetype(size));
    int count = 0;
    std::memcpy(&count, block.constData(), sizeof count);
    qsizetype at = block.indexOf('\0', sizeof count);
    while (at >= 0 && at < block.size() && block[at] == '\0')
        ++at;
    QStringList arguments;
    while (at >= 0 && at < block.size() && arguments.size() < count) {
        qsizetype end = block.indexOf('\0', at);
        if (end < 0)
            end = block.size();
        arguments.append(QString::fromUtf8(block.mid(at, end - at)));
        at = end + 1;
    }
    return arguments;
}

QString ProcessTable::folder(quint32 pid)
{
    proc_vnodepathinfo info{};
    const int size = proc_pidinfo(int(pid), PROC_PIDVNODEPATHINFO, 0, &info, sizeof info);
    return size == int(sizeof info) ? QString::fromUtf8(info.pvi_cdir.vip_path) : QString();
}

QString appPath(quint32 pid)
{
    const QString program = ProcessTable::program(pid);
    const qsizetype end = program.indexOf(".app/");
    return end < 0 ? QString() : program.left(end + 4);
}

bool ProcessTable::isTerminal(quint32 pid, const Process &process)
{
    static const QSet<QString> names{
        "Terminal", "iTerm", "iTerm2", "Ghostty", "Warp", "WezTerm", "Alacritty", "kitty", "Hyper", "Tabby", "Rio",
        "Visual Studio Code", "Visual Studio Code - Insiders", "VSCodium", "Cursor", "Windsurf", "Antigravity", "Zed"};
    return process.isOurs && names.contains(appPath(pid).section(u'/', -1).section(".app", 0, 0));
}
