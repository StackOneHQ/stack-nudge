#pragma once

#include <QHash>
#include <QString>
#include <QStringList>

// What's running, as each system tells it. processchain.cpp makes sense of it.
namespace ProcessTable {

struct Process
{
    quint32 parent = 0;
    bool isOurs = false;    // our own user's, so its details can be read
    QString name;           // may be cut short
    QString tty;            // "/dev/ttys003", or empty without one
};

QHash<quint32, Process> all();
// Where its program is. Empty when that can't be read.
QString program(quint32 pid);
QStringList arguments(quint32 pid);
QString folder(quint32 pid);
// One of its environment's, as it was when it started.
QString variable(quint32 pid, const QByteArray &name);
// A terminal, or an editor with one.
bool isTerminal(quint32 pid, const Process &process);

}
