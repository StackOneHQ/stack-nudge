#include "tokenhistory.h"

#include "wsl.h"

#include <QCoreApplication>
#include <QDir>
#include <QDirIterator>
#include <QPointer>
#include <QThreadPool>

QList<TokenTurn> TokenHistory::readNew(Files &files, const QString &folder, bool codex)
{
    QList<TokenTurn> turns;
    const QDateTime cutoff = QDateTime::currentDateTime().addDays(-1);
    const QByteArray marker = codex ? "token_count" : "\"usage\"";
    QDirIterator found(folder, {"*.jsonl"}, QDir::Files, QDirIterator::Subdirectories);
    while (found.hasNext()) {
        const QFileInfo info = found.nextFileInfo();
        if (info.lastModified() < cutoff) {
            files.remove(info.filePath());
            continue;
        }
        File &known = files[info.filePath()];
        // Shorter than it was: a different file by the same name.
        if (info.size() < known.read)
            known = {};
        QFile file(info.filePath());
        if (info.size() > known.read && file.open(QIODevice::ReadOnly) && file.seek(known.read)) {
            QByteArray useful;
            while (!file.atEnd()) {
                const QByteArray line = file.readLine();
                // Still being written; next time.
                if (!line.endsWith('\n'))
                    break;
                known.read += line.size();
                if (line.contains(marker))
                    useful += line;
            }
            known.turns += codex ? UsageHistory::parseCodex(useful, &known.total) : UsageHistory::parseClaude(useful);
        }
        known.turns.removeIf([&cutoff](const TokenTurn &turn) { return turn.at < cutoff; });
        turns += known.turns;
    }
    return turns;
}

void TokenHistory::refresh()
{
    if (isBusy())
        return;
    m_waiting = 1;
    m_started.start();
    Wsl::runningDistros(this, [this](const QStringList &distros) {
        m_waiting = int(distros.size()) + 1;
        const QPointer<TokenHistory> self(this);
        const QString home = QDir::homePath();
        QThreadPool::globalInstance()->start([self, home, files = m_files] {
            const UsageHistory::Turns turns{readNew(*files, home + "/.claude/projects", false),
                                            readNew(*files, home + "/.codex/sessions", true)};
            QMetaObject::invokeMethod(qApp, [self, turns] {
                if (self)
                    self->finish({}, turns);
            });
        });
        for (const QString &distro : distros) {
            Wsl::run(distro, UsageHistory::scanScript(), 30'000, this, [this, distro](const QByteArray &output) {
                finish(distro, UsageHistory::parseScan(output));
            });
        }
    });
}

void TokenHistory::finish(const QString &place, const UsageHistory::Turns &turns)
{
    m_places.insert(place, {UsageHistory::collapse(turns.claude), UsageHistory::collapse(turns.codex)});
    if (--m_waiting == 0) {
        m_answered = true;
        m_lastSeconds = m_started.isValid() ? int(m_started.elapsed() / 1000) : 0;
    }
    emit updated();
}

QList<TokenTurn> TokenHistory::turns(const QString &agent) const
{
    QList<TokenTurn> all;
    for (const UsageHistory::Turns &turns : m_places)
        all += agent == "codex" ? turns.codex : turns.claude;
    return all;
}

void TokenHistory::showSample(const UsageHistory::Turns &turns)
{
    m_waiting = 1;
    finish({}, turns);
}
