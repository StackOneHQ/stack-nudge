#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>

// One model request, as an agent's transcript reports it.
struct TokenTurn
{
    QDateTime at;
    // Claude writes a line per content block, each repeating the request's
    // usage, and a resumed session repeats old ones. Empty when there's no id.
    QString id;
    qint64 input = 0;       // not counting what came from the cache
    qint64 output = 0;
    qint64 cacheRead = 0;
    qint64 cacheWrite = 0;
    // Only pi's, whose budget is by model.
    QString model = {};
    QString provider = {};
    bool isFree = false;    // a local model

    qint64 withoutCacheReads() const { return input + output + cacheWrite; }
};

// Tokens over time, for the Usage page's graph.
namespace UsageHistory {

enum class Metric { Output, WithoutCacheReads, InputAndCache, Turns };
inline constexpr int metricCount = 4;
inline constexpr int windows[] = {6, 12, 24};   // hours
inline constexpr int barCount = 72;

QString metricLabel(Metric metric);

enum class Source { Claude, Codex, Pi };

// A script that boils a distro's last day of transcripts down to one short line
// per request, so they never leave it, and the parser for those lines.
QByteArray scanScript();
struct Turns { QList<TokenTurn> claude, codex, pi; };
Turns parseScan(const QByteArray &output);
// Only pi's part, for as far back as its budget looks.
QByteArray piScript(int days);

// The same from one transcript's contents.
QList<TokenTurn> parseClaude(const QByteArray &transcript);
// `previousTotal` carries over when a rollout is read in parts.
QList<TokenTurn> parseCodex(const QByteArray &rollout, qint64 *previousTotal = nullptr);
QList<TokenTurn> parsePi(const QByteArray &transcript);

// One turn per request, keeping the largest count of each kind.
QList<TokenTurn> collapse(const QList<TokenTurn> &turns);

struct Bar { QDateTime start; qint64 value = 0; };
// Always `barCount` bars, idle ones at zero. The last is still filling.
QList<Bar> bars(const QList<TokenTurn> &collapsed, Metric metric, int hours, const QDateTime &now);

QString countLabel(qint64 count);

}
