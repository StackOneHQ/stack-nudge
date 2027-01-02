#include "transcripts.h"

#include <QDirIterator>
#include <QFile>

QList<TokenTurn> Transcripts::read(const QString &folder, UsageHistory::Source source, int days)
{
    QList<TokenTurn> turns;
    const QDateTime cutoff = QDateTime::currentDateTime().addDays(-days);
    const QByteArray marker = source == UsageHistory::Source::Codex ? "token_count" : "\"usage\"";
    QDirIterator found(folder, {"*.jsonl"}, QDir::Files, QDirIterator::Subdirectories);
    while (found.hasNext()) {
        const QFileInfo info = found.nextFileInfo();
        if (info.lastModified() < cutoff) {
            m_files.remove(info.filePath());
            continue;
        }
        File &known = m_files[info.filePath()];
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
            known.turns += source == UsageHistory::Source::Codex ? UsageHistory::parseCodex(useful, &known.total)
                : source == UsageHistory::Source::Pi ? UsageHistory::parsePi(useful) : UsageHistory::parseClaude(useful);
        }
        known.turns.removeIf([&cutoff](const TokenTurn &turn) { return turn.at < cutoff; });
        turns += known.turns;
    }
    return turns;
}
