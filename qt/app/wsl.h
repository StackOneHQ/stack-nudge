#pragma once

#include <QByteArray>
#include <QObject>
#include <QProcess>
#include <QStringList>

#include <functional>

// Runs things inside WSL, without blocking and without a console window.
namespace Wsl {

// Only distros that are already running: looking at one that isn't would start
// it. Docker's own are left out.
void runningDistros(QObject *context, std::function<void(const QStringList &)> done);

// Runs a script in a distro and hands back what it printed; nothing on a
// failure to start or a timeout. Dropped if `context` goes first.
void run(const QString &distro, const QByteArray &script, int timeoutMs, QObject *context,
         std::function<void(const QByteArray &)> done);

// The same for a place that may be Windows itself (an empty distro), where the
// shell is the one Git for Windows brings. Nothing when Git isn't installed.
void shell(const QString &distro, const QByteArray &script, int timeoutMs, QObject *context,
           std::function<void(const QByteArray &)> done);

// A process for `sh -c script` with its stdin free, not yet started.
QProcess *command(const QString &distro, const QString &script, QObject *parent);

// Any console program, its window suppressed.
void hideConsole(QProcess &process);

}
