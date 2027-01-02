#include "usagehistory.h"

#include <QHash>
#include <QJsonDocument>
#include <QJsonObject>

#include <algorithm>

namespace {

qint64 valueOf(const TokenTurn &turn, UsageHistory::Metric metric)
{
    switch (metric) {
    case UsageHistory::Metric::Output:            return turn.output;
    case UsageHistory::Metric::WithoutCacheReads: return turn.withoutCacheReads();
    case UsageHistory::Metric::InputAndCache:     return turn.input + turn.cacheRead + turn.cacheWrite;
    case UsageHistory::Metric::Turns:             return 1;
    }
    return 0;
}

template<typename Handle>
void forEachObject(const QByteArray &text, const char *marker, Handle handle)
{
    for (const QByteArray &line : text.split('\n')) {
        if (line.contains(marker))
            handle(QJsonDocument::fromJson(line).object());
    }
}

}

QString UsageHistory::metricLabel(Metric metric)
{
    switch (metric) {
    case Metric::Output:            return "Output tokens";
    case Metric::WithoutCacheReads: return "Tokens without cache reads";
    case Metric::InputAndCache:     return "Input and cache tokens";
    case Metric::Turns:             return "Requests";
    }
    return {};
}

// C, X or P (Claude, Codex, pi), time, id, input, output, cache read, cache write;
// and for pi its model, provider and 1 when that costs nothing.
// Quotes inside a JSON string are escaped, so "key": only ever matches a key.
QByteArray UsageHistory::scanScript()
{
    return R"SH(
export LC_ALL=C
[ -d "$HOME/.claude/projects" ] && find "$HOME/.claude/projects" -name '*.jsonl' -mmin -1440 -exec awk '
function num(s, k,  i) { i = index(s, "\"" k "\":"); return i ? substr(s, i + length(k) + 3, 18) + 0 : 0 }
function str(s, k,  i, r) { i = index(s, "\"" k "\":\""); if (!i) return ""; r = substr(s, i + length(k) + 4, 90); return substr(r, 1, index(r, "\"") - 1) }
/"type":"assistant"/ && /"usage":\{/ {
  u = $0; while (i = index(u, "\"usage\":{")) u = substr(u, i + 9)
  t = str(u, "timestamp"); if (t == "") t = str($0, "timestamp")
  r = str(u, "requestId"); if (r == "") r = str($0, "requestId"); if (r == "") r = str(u, "uuid")
  printf "C\t%s\t%s\t%d\t%d\t%d\t%d\n", t, r, num(u, "input_tokens"), num(u, "output_tokens"), num(u, "cache_read_input_tokens"), num(u, "cache_creation_input_tokens")
}' {} +
[ -d "$HOME/.codex/sessions" ] && find "$HOME/.codex/sessions" -name '*.jsonl' -mmin -1440 -exec awk '
function num(s, k,  i) { i = index(s, "\"" k "\":"); return i ? substr(s, i + length(k) + 3, 18) + 0 : 0 }
function str(s, k,  i, r) { i = index(s, "\"" k "\":\""); if (!i) return ""; r = substr(s, i + length(k) + 4, 90); return substr(r, 1, index(r, "\"") - 1) }
FNR == 1 { last = -1 }
/"token_count"/ {
  i = index($0, "\"total_token_usage\":{"); j = index($0, "\"last_token_usage\":{"); if (!i || !j) next
  total = num(substr($0, i), "total_tokens"); if (total == last) next; last = total
  u = substr($0, j); c = num(u, "cached_input_tokens"); n = num(u, "input_tokens") - c
  printf "X\t%s\t\t%d\t%d\t%d\t0\n", str($0, "timestamp"), n > 0 ? n : 0, num(u, "output_tokens"), c
}' {} +
)SH" + piScript(1) + "exit 0\n";
}

// Whatever else has a "model" in it, such as a tool's input, comes before the
// message's own.
QByteArray UsageHistory::piScript(int days)
{
    return R"SH(
export LC_ALL=C
[ -d "$HOME/.pi/agent/sessions" ] && find "$HOME/.pi/agent/sessions" -name '*.jsonl' -mmin -)SH" + QByteArray::number(days * 1440) + R"SH( -exec awk '
function num(s, k,  i) { i = index(s, "\"" k "\":"); return i ? substr(s, i + length(k) + 3, 18) + 0 : 0 }
function str(s, k,  i, r) { i = index(s, "\"" k "\":\""); if (!i) return ""; r = substr(s, i + length(k) + 4, 90); return substr(r, 1, index(r, "\"") - 1) }
function last(s, k,  i, r) { r = ""; while (i = index(s, "\"" k "\":\"")) { s = substr(s, i + length(k) + 4); r = substr(s, 1, index(s, "\"") - 1) } return r }
/"role":"assistant"/ && /"usage":\{/ {
  u = $0; while (i = index(u, "\"usage\":{")) u = substr(u, i + 9)
  h = substr($0, 1, length($0) - length(u))
  n = num(u, "input"); r = num(u, "cacheRead"); w = num(u, "cacheWrite"); o = num(u, "output")
  rest = num(u, "totalTokens") - n - r - w; if (rest > o) o = rest
  printf "P\t%s\t%s\t%d\t%d\t%d\t%d\t%s\t%s\t%d\n", str($0, "timestamp"), str($0, "id"), n, o, r, w, last(h, "model"), last(h, "provider"), num(u, "total") <= 0
}' {} +
)SH";
}

UsageHistory::Turns UsageHistory::parseScan(const QByteArray &output)
{
    Turns turns;
    for (const QByteArray &line : output.split('\n')) {
        const QList<QByteArray> fields = line.split('\t');
        const bool isPi = fields[0] == "P";
        if (fields.size() != (isPi ? 10 : 7))
            continue;
        TokenTurn turn{QDateTime::fromString(QString::fromLatin1(fields[1]), Qt::ISODateWithMs),
                             QString::fromLatin1(fields[2]), fields[3].toLongLong(), fields[4].toLongLong(),
                             fields[5].toLongLong(), fields[6].toLongLong()};
        if (isPi) {
            turn.model = QString::fromUtf8(fields[7]);
            turn.provider = QString::fromUtf8(fields[8]);
            turn.isFree = fields[9] == "1";
        }
        if (turn.at.isValid())
            (isPi ? turns.pi : fields[0] == "C" ? turns.claude : turns.codex).append(turn);
    }
    return turns;
}

QList<TokenTurn> UsageHistory::parseClaude(const QByteArray &transcript)
{
    QList<TokenTurn> turns;
    forEachObject(transcript, "\"usage\"", [&turns](const QJsonObject &record) {
        const QJsonObject usage = record["message"].toObject()["usage"].toObject();
        const auto at = QDateTime::fromString(record["timestamp"].toString(), Qt::ISODateWithMs);
        if (record["type"].toString() != "assistant" || usage.isEmpty() || !at.isValid())
            return;
        const QString request = record["requestId"].toString();
        turns.append({at, request.isEmpty() ? record["uuid"].toString() : request, usage["input_tokens"].toInteger(),
                      usage["output_tokens"].toInteger(), usage["cache_read_input_tokens"].toInteger(),
                      usage["cache_creation_input_tokens"].toInteger()});
    });
    return turns;
}

QList<TokenTurn> UsageHistory::parseCodex(const QByteArray &rollout, qint64 *previousTotal)
{
    QList<TokenTurn> turns;
    qint64 previous = previousTotal ? *previousTotal : -1;
    forEachObject(rollout, "token_count", [&](const QJsonObject &record) {
        const QJsonObject info = record["payload"].toObject()["info"].toObject();
        const QJsonObject last = info["last_token_usage"].toObject();
        const auto at = QDateTime::fromString(record["timestamp"].toString(), Qt::ISODateWithMs);
        // A change to the rate limits repeats the last turn's count.
        const qint64 total = info["total_token_usage"].toObject()["total_tokens"].toInteger();
        if (last.isEmpty() || !at.isValid() || total == previous)
            return;
        previous = total;
        // Codex counts cached input as input, and reasoning as output.
        const qint64 cached = last["cached_input_tokens"].toInteger();
        turns.append({at, {}, std::max<qint64>(0, last["input_tokens"].toInteger() - cached),
                      last["output_tokens"].toInteger(), cached, 0});
    });
    if (previousTotal)
        *previousTotal = previous;
    return turns;
}

QList<TokenTurn> UsageHistory::parsePi(const QByteArray &transcript)
{
    QList<TokenTurn> turns;
    forEachObject(transcript, "\"usage\"", [&turns](const QJsonObject &record) {
        const QJsonObject message = record["message"].toObject();
        const QJsonObject usage = message["usage"].toObject();
        const auto at = QDateTime::fromString(record["timestamp"].toString(), Qt::ISODateWithMs);
        if (message["role"].toString() != "assistant" || usage.isEmpty() || !at.isValid())
            return;
        TokenTurn turn{at, record["id"].toString(), usage["input"].toInteger(), usage["output"].toInteger(),
                       usage["cacheRead"].toInteger(), usage["cacheWrite"].toInteger()};
        // `output` has the reasoning in it, except from a provider or two.
        turn.output = std::max(turn.output, usage["totalTokens"].toInteger() - turn.input - turn.cacheRead - turn.cacheWrite);
        turn.model = message["model"].toString();
        turn.provider = message["provider"].toString();
        turn.isFree = usage["cost"].toObject()["total"].toDouble() <= 0;
        turns.append(turn);
    });
    return turns;
}

QList<TokenTurn> UsageHistory::collapse(const QList<TokenTurn> &turns)
{
    QList<TokenTurn> collapsed;
    QHash<QString, qsizetype> seen;
    for (const TokenTurn &turn : turns) {
        const auto known = turn.id.isEmpty() ? seen.cend() : seen.constFind(turn.id);
        if (known == seen.cend()) {
            if (!turn.id.isEmpty())
                seen.insert(turn.id, collapsed.size());
            collapsed.append(turn);
            continue;
        }
        TokenTurn &kept = collapsed[*known];
        kept.at = std::min(kept.at, turn.at);
        kept.input = std::max(kept.input, turn.input);
        kept.output = std::max(kept.output, turn.output);
        kept.cacheRead = std::max(kept.cacheRead, turn.cacheRead);
        kept.cacheWrite = std::max(kept.cacheWrite, turn.cacheWrite);
    }
    return collapsed;
}

QList<UsageHistory::Bar> UsageHistory::bars(const QList<TokenTurn> &collapsed, Metric metric, int hours,
                                            const QDateTime &now)
{
    // On the clock's own multiples, so bars don't shift between refreshes.
    const qint64 width = hours * 3600 / barCount;
    const qint64 first = (now.toSecsSinceEpoch() / width - (barCount - 1)) * width;
    QList<Bar> bars;
    for (int i = 0; i < barCount; ++i)
        bars.append({QDateTime::fromSecsSinceEpoch(first + i * width)});
    for (const TokenTurn &turn : collapsed) {
        const qint64 offset = turn.at.toSecsSinceEpoch() - first;
        if (offset >= 0 && offset / width < barCount)
            bars[offset / width].value += valueOf(turn, metric);
    }
    return bars;
}

QString UsageHistory::countLabel(qint64 count)
{
    if (count >= 999'950)
        return QString::number(count / 1e6, 'f', 1) + "M";
    if (count >= 1'000)
        return QString::number(count / 1e3, 'f', count < 9'950 ? 1 : 0) + "K";
    return QString::number(count);
}
