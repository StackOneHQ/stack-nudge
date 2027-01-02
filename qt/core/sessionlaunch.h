#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>
#include <QStringList>

// A Claude Code session on disk that could be picked up again.
struct RecentSession
{
    QString id;
    QString distro;     // empty on this computer itself
    QString folder;
    QString title;
    QDateTime at;
};

// Resuming and starting sessions from the Sessions page.
namespace SessionLaunch {

// The form Claude Code writes, so an id can be put in a command as it is.
bool isSessionId(const QString &id);

// From the two ends of a transcript: these run to hundreds of megabytes. An
// empty folder in the result means it can't be resumed.
RecentSession parseTranscript(const QString &id, const QByteArray &head, const QByteArray &tail,
                              const QDateTime &modified);

// A script listing a distro's newest sessions, and the parser for its output.
QByteArray recentScript();
QList<RecentSession> parseRecent(const QByteArray &output, const QString &distro);

// Git checkouts directly under a folder, one path a line.
QByteArray reposScript(const QString &root);
bool isWindowsPath(const QString &path);

// Newest first, without those running now.
QList<RecentSession> offer(QList<RecentSession> sessions, const QStringList &running, int limit);

// Arguments for wt.exe to open a window running Claude Code in a folder. With
// no session id it starts a new one. The shell stays when Claude exits.
QStringList terminalArguments(const QString &distro, const QString &folder, const QString &sessionId = {});

}
