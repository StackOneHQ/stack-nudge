#include "sessionlauncher.h"

#include "platform.h"
#include "terminalwindow.h"
#include "wsl.h"

#include <QDir>

#include <algorithm>
#include <memory>

namespace {

constexpr qint64 chunk = 128 * 1024;

QList<RecentSession> localRecent()
{
    QList<QFileInfo> files;
    const QDir root(QDir::homePath() + "/.claude/projects");
    for (const QString &project : root.entryList(QDir::Dirs | QDir::NoDotAndDotDot))
        files += QDir(root.filePath(project)).entryInfoList({"*.jsonl"}, QDir::Files);
    files.removeIf([](const QFileInfo &file) { return !SessionLaunch::isSessionId(file.completeBaseName()); });
    std::sort(files.begin(), files.end(),
              [](const QFileInfo &a, const QFileInfo &b) { return a.lastModified() > b.lastModified(); });
    QList<RecentSession> sessions;
    for (const QFileInfo &info : files.mid(0, 40)) {
        QFile file(info.filePath());
        if (!file.open(QIODevice::ReadOnly))
            continue;
        const QByteArray head = file.read(chunk);
        file.seek(std::max<qint64>(0, file.size() - chunk));
        const RecentSession session = SessionLaunch::parseTranscript(info.completeBaseName(), head, file.readAll(),
                                                                     info.lastModified());
        if (!session.folder.isEmpty() && QFileInfo(session.folder).isDir())
            sessions.append(session);
    }
    return sessions;
}

// Asks every running distro and adds up the answers.
void askDistros(QObject *context, const QByteArray &script, const QList<RecentSession> &already,
                const std::function<QList<RecentSession>(const QByteArray &, const QString &)> &parse,
                SessionLauncher::Found done)
{
    Wsl::runningDistros(context, [=](const QStringList &distros) {
        const auto found = std::make_shared<QList<RecentSession>>(already);
        const auto waiting = std::make_shared<qsizetype>(distros.size());
        if (distros.isEmpty())
            done(*found);
        for (const QString &distro : distros) {
            Wsl::run(distro, script, 8000, context, [=](const QByteArray &output) {
                *found += parse(output, distro);
                if (--*waiting == 0)
                    done(*found);
            });
        }
    });
}

}

void SessionLauncher::findRecent(Found done)
{
    askDistros(this, SessionLaunch::recentScript(), localRecent(), SessionLaunch::parseRecent, std::move(done));
}

void SessionLauncher::findRepos(const QString &root, Found done)
{
    if (SessionLaunch::isWindowsPath(root)) {
        QList<RecentSession> repos;
        for (const QFileInfo &info : QDir(root).entryInfoList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name)) {
            if (QFileInfo::exists(info.filePath() + "/.git"))
                repos.append({{}, {}, QDir::toNativeSeparators(info.filePath()), {}, {}});
        }
        done(repos);
        return;
    }
    const auto parse = [](const QByteArray &output, const QString &distro) {
        QList<RecentSession> repos;
        for (const QByteArray &line : output.split('\n')) {
            if (!line.isEmpty())
                repos.append({{}, distro, QString::fromUtf8(line), {}, {}});
        }
        return repos;
    };
    if (!Platform::hasWsl) {
        Wsl::shell({}, SessionLaunch::reposScript(root), 8000, this,
                   [parse, done = std::move(done)](const QByteArray &output) { done(parse(output, {})); });
        return;
    }
    askDistros(this, SessionLaunch::reposScript(root), {}, parse, std::move(done));
}

bool SessionLauncher::open(const RecentSession &session)
{
    return openTerminalWindow(session);
}
