#include "processtable.h"

#include "apppath.h"

#include <QSet>

#include <cstring>
#include <vector>

#include <libproc.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <unistd.h>

namespace {

struct Start { QStringList arguments; QList<QByteArray> environment; };

// The number of arguments, the program's path, padding, each argument, then
// each variable.
Start startedWith(quint32 pid)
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
    Start start;
    while (at >= 0 && at < block.size()) {
        qsizetype end = block.indexOf('\0', at);
        if (end < 0)
            end = block.size();
        const QByteArray text = block.mid(at, end - at);
        if (start.arguments.size() < count)
            start.arguments.append(QString::fromUtf8(text));
        else if (text.isEmpty())
            break;
        else
            start.environment.append(text);
        at = end + 1;
    }
    return start;
}

}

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
    // Finding a name looks through all of /dev.
    QHash<dev_t, QString> ttys;
    for (size_t i = 0; i < size / sizeof(kinfo_proc); ++i) {
        const kinfo_proc &entry = entries[i];
        const dev_t device = entry.kp_eproc.e_tdev;
        if (device != NODEV && !ttys.contains(device)) {
            const char *name = devname(device, S_IFCHR);
            ttys.insert(device, name && std::strncmp(name, "tty", 3) == 0 ? "/dev/" + QString::fromUtf8(name) : QString());
        }
        processes.insert(quint32(entry.kp_proc.p_pid),
                         {quint32(entry.kp_eproc.e_ppid), entry.kp_eproc.e_ucred.cr_uid == getuid(),
                          QString::fromUtf8(entry.kp_proc.p_comm), ttys.value(device)});
    }
    return processes;
}

QString ProcessTable::program(quint32 pid)
{
    char path[PROC_PIDPATHINFO_MAXSIZE];
    const int length = proc_pidpath(int(pid), path, sizeof path);
    return length > 0 ? QString::fromUtf8(path, length) : QString();
}

QStringList ProcessTable::arguments(quint32 pid)
{
    return startedWith(pid).arguments;
}

QString ProcessTable::variable(quint32 pid, const QByteArray &name)
{
    for (const QByteArray &entry : startedWith(pid).environment) {
        if (entry.startsWith(name + '='))
            return QString::fromUtf8(entry.mid(name.size() + 1));
    }
    return {};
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
    // iTerm keeps its tabs in a program of its own, outside the app.
    return process.isOurs && (process.name.startsWith("iTermServer") || names.contains(appPath(pid).section(u'/', -1).section(".app", 0, 0)));
}
