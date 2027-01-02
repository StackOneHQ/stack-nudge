#pragma once

#include "usagehistory.h"

#include <QHash>

// Reads the turns in a folder of transcripts, and the next time only what was
// added to them. One thread at a time.
class Transcripts
{
public:
    QList<TokenTurn> read(const QString &folder, UsageHistory::Source source, int days);

private:
    // What has been read of one so far. They only ever grow, and some reach a
    // gigabyte.
    struct File { qint64 read = 0; qint64 total = -1; QList<TokenTurn> turns; };
    QHash<QString, File> m_files;
};
