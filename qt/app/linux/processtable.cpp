#include "processtable.h"

#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QSet>

#include <sys/sysmacros.h>
#include <unistd.h>

namespace {

QByteArray read(quint32 pid, const char *name)
{
    QFile file(QString("/proc/%1/%2").arg(pid).arg(QLatin1String(name)));
    return file.open(QIODevice::ReadOnly) ? file.readAll() : QByteArray();
}

QString link(quint32 pid, const char *name)
{
    return QFile::symLinkTarget(QString("/proc/%1/%2").arg(pid).arg(QLatin1String(name)));
}

// Only the ones a terminal gives out; a console has no tab to find.
QString ttyName(int device)
{
    const unsigned kind = gnu_dev_major(dev_t(device));
    return kind >= 136 && kind < 144 ? QString("/dev/pts/%1").arg((kind - 136) * 256 + gnu_dev_minor(dev_t(device))) : QString();
}

}

QHash<quint32, ProcessTable::Process> ProcessTable::all()
{
    QHash<quint32, Process> processes;
    for (const QFileInfo &info : QDir("/proc").entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot)) {
        bool isPid = false;
        const quint32 pid = info.fileName().toUInt(&isPid);
        if (!isPid)
            continue;
        // "12 (name) S parent group session tty …", and the name can hold anything.
        const QByteArray stat = read(pid, "stat");
        const qsizetype open = stat.indexOf('(');
        const qsizetype close = stat.lastIndexOf(')');
        const QList<QByteArray> fields = stat.mid(close + 2).split(' ');
        if (open < 0 || close < open || fields.size() < 5)
            continue;
        processes.insert(pid, {fields[1].toUInt(), info.ownerId() == getuid(),
                               QString::fromUtf8(stat.mid(open + 1, close - open - 1)), ttyName(fields[4].toInt())});
    }
    return processes;
}

QString ProcessTable::program(quint32 pid)
{
    return link(pid, "exe");
}

QStringList ProcessTable::arguments(quint32 pid)
{
    QByteArray line = read(pid, "cmdline");
    if (line.endsWith('\0'))
        line.chop(1);
    QStringList arguments;
    for (const QByteArray &argument : line.split('\0'))
        arguments.append(QString::fromUtf8(argument));
    return arguments;
}

QString ProcessTable::folder(quint32 pid)
{
    return link(pid, "cwd");
}

QString ProcessTable::variable(quint32 pid, const QByteArray &name)
{
    for (const QByteArray &entry : read(pid, "environ").split('\0')) {
        if (entry.startsWith(name + '='))
            return QString::fromUtf8(entry.mid(name.size() + 1));
    }
    return {};
}

bool ProcessTable::isTerminal(quint32 pid, const Process &process)
{
    static const QSet<QString> names{
        "gnome-terminal-server", "ptyxis", "ptyxis-agent", "kgx", "konsole", "yakuake", "xfce4-terminal", "mate-terminal",
        "tilix", "terminator", "alacritty", "kitty", "wezterm-gui", "ghostty", "foot", "xterm", "urxvt", "st", "warp",
        "code", "code-insiders", "codium", "cursor", "windsurf", "zed", "zed-editor"};
    return process.isOurs && (names.contains(process.name) || names.contains(program(pid).section(u'/', -1)));
}
