#include "usage.h"

#include <QHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QJsonArray>
#include <QLocale>
#include <QMap>
#include <QProcess>
#include <QRegularExpression>
#include <QSet>
#include <QTimeZone>

#include <algorithm>
#include <tuple>

namespace {

constexpr qint64 fiveHours = 5 * 3600;
constexpr qint64 sevenDays = 7 * 24 * 3600;

// Finds a tool the way its user's shell would, and puts its folder on PATH for
// the node it may need. Windows' own copies, which WSL also has on PATH, don't
// count: they're signed in separately.
const char findTool[] = R"SH(
find_tool() {
  tool=$HOME/.local/bin/$1
  [ -x "$tool" ] || tool=$(command -v "$1")
  case "$tool" in /mnt/*) tool= ;; esac
  [ -n "$tool" ] || tool=$(timeout 5 "${SHELL:-/bin/sh}" -lic "command -v $1" 2>/dev/null < /dev/null | tail -n 1)
  case "$tool" in /mnt/*) return 1 ;; /*) ;; *) return 1 ;; esac
  PATH=$(dirname "$tool"):$PATH
}
)SH";

QByteArray exported(const QByteArray &name, const QString &folder)
{
    return folder.isEmpty() ? QByteArray() : name + "='" + folder.toUtf8().replace("'", "'\\''") + "'; export " + name + '\n';
}

QByteArray section(const QByteArray &output, const QByteArray &name)
{
    const QByteArray header = '\x1e' + name + '\n';
    const qsizetype start = output.indexOf(header);
    if (start < 0)
        return {};
    const qsizetype body = start + header.size();
    const qsizetype end = output.indexOf('\x1e', body);
    return output.mid(body, end < 0 ? -1 : end - body);
}

QString windowName(qint64 secs)
{
    if (secs == fiveHours) return "Current session";
    if (secs == sevenDays) return "Current week";
    if (secs <= 0)         return "Limit";
    if (secs % 86400 == 0) return QString("Current window (%1d)").arg(secs / 86400);
    if (secs % 3600 == 0)  return QString("Current window (%1h)").arg(secs / 3600);
    return QString("Current window (%1m)").arg(secs / 60);
}

QList<QuotaTier> claudeCache(const QJsonObject &config, QDateTime &measuredAt)
{
    const QJsonObject cached = config["cachedUsageUtilization"].toObject();
    const QString owner = cached["accountUuid"].toString();
    // Left over from another login.
    if (!owner.isEmpty() && owner != config["oauthAccount"][QLatin1String("accountUuid")].toString())
        return {};
    const QJsonObject limits = cached["utilization"].toObject();
    QList<QuotaTier> tiers;
    const auto add = [&](const char *key, const char *name, qint64 window) {
        const QJsonObject limit = limits[QLatin1String(key)].toObject();
        if (!limit["utilization"].isDouble())
            return;
        tiers.append({name, limit["utilization"].toDouble(),
                      QDateTime::fromString(limit["resets_at"].toString(), Qt::ISODateWithMs), window});
    };
    add("five_hour", "Current session", fiveHours);
    add("seven_day", "Current week (all models)", sevenDays);
    add("seven_day_opus", "Current week (Opus only)", sevenDays);
    add("seven_day_sonnet", "Current week (Sonnet only)", sevenDays);
    measuredAt = QDateTime::fromMSecsSinceEpoch(cached["fetchedAtMs"].toInteger());
    return tiers;
}

}

double QuotaTier::elapsed(const QDateTime &now) const
{
    if (windowSecs <= 0 || !resetsAt.isValid() || resetsAt <= now)
        return -1;
    return std::clamp(1.0 - double(now.secsTo(resetsAt)) / double(windowSecs), 0.0, 1.0);
}

QString QuotaTier::paceWarning(const QDateTime &now) const
{
    const double clock = elapsed(now);
    const double ahead = used - clock * 100;
    return clock < 0 || ahead < 5 ? QString() : QString("%1% ahead of pace").arg(qRound(ahead));
}

QString QuotaTier::resetLabel(const QDateTime &now) const
{
    if (!resetsAt.isValid() || resetsAt <= now)
        return {};
    const qint64 secs = now.secsTo(resetsAt);
    const QString left = secs >= 86400 ? QString("%1d %2h").arg(secs / 86400).arg(secs % 86400 / 3600)
        : secs >= 3600 ? QString("%1h %2m").arg(secs / 3600).arg(secs % 3600 / 60)
                       : QString("%1m").arg(std::max<qint64>(1, secs / 60));
    const QDateTime local = resetsAt.toLocalTime();
    const QString clock = QLocale::c().toString(local, local.time().minute() ? "MMM d 'at' h:mmap" : "MMM d 'at' hap");
    return QStringLiteral("in %1 \u00B7 %2").arg(left, clock);
}

// --strict-mcp-config starts no MCP servers, which /usage never needs; a
// `claude` too old to know it prints nothing, and is asked again without. Each
// run leaves an empty session behind, so it happens in a folder of its own and
// that one session file is removed.
QByteArray Usage::claudeScript(bool withPlan, const QString &folder)
{
    return exported("CLAUDE_CONFIG_DIR", folder) + findTool + R"SH(
printf '\036config\n'; cat "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json" 2>/dev/null
find_tool claude || exit 0
printf '\036found\nyes\n'
dir=/tmp/stack-nudge-usage-$(id -u)
mkdir -p "$dir" && cd "$dir" || exit 0
)SH" + (withPlan ? "printf '\\036auth\\n'; timeout 8 \"$tool\" auth status --json < /dev/null 2>/dev/null\n" : "") + R"SH(
usage=$(timeout 25 "$tool" --print --strict-mcp-config --output-format json /usage < /dev/null 2>/dev/null)
code=$?
[ -n "$usage" ] || [ $code = 124 ] || usage=$(timeout 25 "$tool" --print --output-format json /usage < /dev/null 2>/dev/null)
printf '\036usage\n%s\n' "$usage"
id=$(printf '%s' "$usage" | sed -n 's/.*"session_id" *: *"\([0-9a-f-]*\)".*/\1/p' | head -n 1)
saved="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects/$(printf '%s' "$dir" | sed 's#[/.]#-#g')"
[ -z "$id" ] || rm -f "${saved:?}/${id:?}.jsonl"
)SH";
}

UsageReading Usage::parseClaude(const QByteArray &output, const QDateTime &now)
{
    UsageReading reading;
    reading.agent = "claude";
    const QJsonObject config = QJsonDocument::fromJson(section(output, "config")).object();
    const QJsonObject login = config["oauthAccount"].toObject();
    const QString organization = login["organizationName"].toString();
    reading.accountId = login["accountUuid"].toString() + u'/' + login["organizationUuid"].toString();
    reading.account = login["emailAddress"].toString();
    // Claude Code names a personal plan "<email>'s Organization".
    if (!organization.isEmpty() && !organization.endsWith("'s Organization"))
        reading.account += QStringLiteral(" \u00B7 ") + organization;
    reading.plan = QJsonDocument::fromJson(section(output, "auth"))["subscriptionType"].toString();

    reading.tiers = parseClaudeText(QJsonDocument::fromJson(section(output, "usage"))["result"].toString(), now);
    reading.measuredAt = now;
    // Claude Code's own last reading, when it wouldn't give a new one.
    if (reading.tiers.isEmpty())
        reading.tiers = claudeCache(config, reading.measuredAt);
    if (reading.tiers.isEmpty())
        reading.problem = "No limits to show. Run `claude /usage` to check your session.";
    return reading;
}

// "Current week (all models): 2% used · day 1 of 7 · resets Jan 7, 10pm (Europe/London)"
QList<QuotaTier> Usage::parseClaudeText(const QString &text, const QDateTime &now)
{
    static const QRegularExpression pattern(QStringLiteral("^Current (.+?): (\\d+)% used(?: \u00B7 (.+))?$"));
    QList<QuotaTier> tiers;
    for (const QString &line : text.split(u'\n')) {
        const auto match = pattern.match(line.trimmed());
        if (!match.hasMatch())
            continue;
        const QString name = match.captured(1);
        QuotaTier tier{"Current " + name, match.captured(2).toDouble(), {}, 0};
        tier.windowSecs = name == "session" ? fiveHours : name.startsWith("week") ? sevenDays : 0;
        for (const QString &part : match.captured(3).split(QStringLiteral(" \u00B7 "))) {
            if (part.startsWith("resets "))
                tier.resetsAt = parseReset(part.mid(7), now);
        }
        tiers.append(tier);
    }
    return tiers;
}

QDateTime Usage::parseReset(const QString &text, const QDateTime &now)
{
    static const QRegularExpression pattern(
        "^(?:([A-Z][a-z]{2}) (\\d{1,2})(?:,| at) )?(\\d{1,2})(?::(\\d{2}))?(am|pm)(?: \\(([^)]+)\\))?$");
    const auto match = pattern.match(text.trimmed());
    if (!match.hasMatch())
        return {};
    const QTimeZone named(match.captured(6).toLatin1());
    const QTimeZone zone = named.isValid() ? named : QTimeZone::systemTimeZone();
    const QDate today = now.toTimeZone(zone).date();
    const int hour = match.captured(3).toInt() % 12 + (match.captured(5) == "pm" ? 12 : 0);
    const QTime time(hour, match.captured(4).toInt());
    if (!time.isValid())
        return {};
    if (match.captured(1).isEmpty()) {
        const QDateTime candidate(today, time, zone);
        return candidate > now ? candidate : candidate.addDays(1);
    }
    static const QStringList months{"Jan", "Feb", "Mar", "Apr", "May", "Jun",
                                    "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
    const int month = int(months.indexOf(match.captured(1))) + 1;
    // No year is given, so it's whichever puts the date nearest to now.
    QDateTime best;
    for (int year = today.year() - 1; year <= today.year() + 1; ++year) {
        const QDateTime candidate(QDate(year, month, match.captured(2).toInt()), time, zone);
        if (candidate.isValid() && (!best.isValid() || std::abs(now.secsTo(candidate)) < std::abs(now.secsTo(best))))
            best = candidate;
    }
    return best;
}

// As one `sh -c` argument rather than on stdin, which is the server's.
QString Usage::codexCommand(const QString &folder)
{
    return QString::fromUtf8(exported("CODEX_HOME", folder)) + QLatin1String(findTool) + "find_tool codex || exit 3\nexec \"$tool\" app-server 2>/dev/null\n";
}

// The limits are asked for twice, because versions disagree on whether that
// request takes parameters, and the wrong form is refused outright.
QByteArray Usage::codexRequests()
{
    return R"({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"stack-nudge","version":"0"}}}
{"jsonrpc":"2.0","method":"initialized","params":{}}
{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{"supportsLunaReserve":false,"excludeResetCreditDetails":true}}
{"jsonrpc":"2.0","id":3,"method":"account/rateLimits/read"}
{"jsonrpc":"2.0","id":4,"method":"account/read","params":{"refreshToken":false}}
)";
}

bool Usage::parseCodex(const QByteArray &output, const QDateTime &now, UsageReading &reading)
{
    QHash<int, QJsonObject> replies;
    for (const QByteArray &line : output.split('\n')) {
        const QJsonObject reply = QJsonDocument::fromJson(line).object();
        if (reply.contains("result") || reply.contains("error"))
            replies.insert(reply["id"].toInt(), reply);
    }
    if (!replies.contains(2) || !replies.contains(3) || !replies.contains(4))
        return false;

    reading.agent = "codex";
    reading.measuredAt = now;
    const QJsonObject account = replies[4][QLatin1String("result")][QLatin1String("account")].toObject();
    reading.account = account["email"].toString();
    reading.accountId = reading.account;
    reading.plan = account["planType"].toString();
    for (int id : {2, 3}) {
        const QJsonObject limits = replies[id][QLatin1String("result")][QLatin1String("rateLimits")].toObject();
        for (const char *slot : {"primary", "secondary"}) {
            const QJsonObject limit = limits[QLatin1String(slot)].toObject();
            if (!limit["usedPercent"].isDouble())
                continue;
            const qint64 window = limit["windowDurationMins"].toInteger() * 60;
            const qint64 resets = limit["resetsAt"].toInteger();
            reading.tiers.append({windowName(window), limit["usedPercent"].toDouble(),
                                  resets > 0 ? QDateTime::fromSecsSinceEpoch(resets) : QDateTime(), window});
        }
        if (!reading.tiers.isEmpty())
            return true;
    }
    const QString error = replies[2][QLatin1String("error")][QLatin1String("message")].toString() + replies[3][QLatin1String("error")][QLatin1String("message")].toString();
    reading.problem = account.isEmpty() ? "Signed out. Run `codex login`."
        : error.contains("401") ? "Codex's sign-in has expired. Run `codex login`."
                                : "Codex gave no limits for this login.";
    return true;
}

QByteArray Usage::agyScript()
{
    return QByteArray(findTool) + R"SH(
find_tool agy || exit 0
timeout 5 "$tool" --help < /dev/null 2>&1 | grep -q '^ *usage ' || exit 0
timeout 25 "$tool" --log-file /dev/null usage --json < /dev/null 2>/dev/null
)SH";
}

bool Usage::agyHasUsage(const QByteArray &help)
{
    for (const QByteArray &line : help.split('\n')) {
        if (line.trimmed().startsWith("usage "))
            return true;
    }
    return false;
}

// Each run would leave a log behind.
QStringList Usage::agyArguments()
{
    return {"--log-file", QProcess::nullDevice(), "usage", "--json"};
}

std::optional<UsageReading> Usage::parseAgy(const QByteArray &output, const QDateTime &now)
{
    const QJsonObject answer = QJsonDocument::fromJson(output.mid(std::max<qsizetype>(0, output.indexOf('{')))).object();
    UsageReading reading;
    reading.agent = "agy";
    reading.measuredAt = now;
    for (const QJsonValue &group : answer["command"][QLatin1String("data")][QLatin1String("groups")].toArray()) {
        QString models = group[QLatin1String("name")].toString();
        models.remove(QRegularExpression(" models$", QRegularExpression::CaseInsensitiveOption));
        for (const QJsonValue &bucket : group[QLatin1String("buckets")].toArray()) {
            const QJsonValue left = bucket[QLatin1String("remaining_fraction")];
            if (!left.isDouble())
                continue;
            const QString window = bucket[QLatin1String("window")].toString();
            const qint64 secs = window == "weekly" ? sevenDays : window == "5h" ? fiveHours : 0;
            reading.tiers.append({models + QStringLiteral(" \u00B7 ") + (secs ? windowName(secs).toLower() : window),
                                  std::clamp((1 - left.toDouble()) * 100, 0.0, 100.0),
                                  QDateTime::fromString(bucket[QLatin1String("reset_time")].toString(), Qt::ISODate), secs});
        }
    }
    // Shortest first, as the others are, then fullest, which the widget shows.
    std::stable_sort(reading.tiers.begin(), reading.tiers.end(), [](const QuotaTier &a, const QuotaTier &b) {
        return a.windowSecs != b.windowSecs ? a.windowSecs < b.windowSecs : a.used > b.used;
    });
    return reading.tiers.isEmpty() ? std::nullopt : std::optional(reading);
}

std::optional<UsageReading> Usage::piReading(const QList<TokenTurn> &collapsed, const PiBudget &budget, const QDateTime &now,
                                             Qt::DayOfWeek weekStart)
{
    UsageReading reading;
    reading.agent = "pi";
    reading.plan = "budget";
    reading.measuredAt = now;
    const QDate today = now.date();
    const QDate monday = today.addDays(-((today.dayOfWeek() - int(weekStart) + 7) % 7));
    for (const int days : {1, 7}) {
        const QDateTime start = (days == 1 ? today : monday).startOfDay();
        const QDateTime end = (days == 1 ? today : monday).addDays(days).startOfDay();
        // One model can be had from two providers, or both free and paid for.
        QMap<std::tuple<QString, QString, bool>, qint64> spent;
        QMap<QString, QSet<QString>> providers;
        for (const TokenTurn &turn : collapsed) {
            if (turn.at < start || turn.at >= end || turn.withoutCacheReads() <= 0)
                continue;
            spent[{turn.model, turn.provider, turn.isFree}] += turn.withoutCacheReads();
            providers[turn.model].insert(turn.provider);
        }
        QList<QuotaTier> tiers;
        for (auto it = spent.cbegin(); it != spent.cend(); ++it) {
            const auto &[model, provider, isFree] = it.key();
            const qint64 allowed = (isFree ? budget.local : budget.paid) * days;
            if (allowed <= 0)
                continue;
            const QString name = (model.isEmpty() ? QStringLiteral("Unknown model") : model)
                + (providers[model].size() > 1 ? " (" + provider + u')' : QString());
            // Past 100% too: going over is what a budget is there to show.
            tiers.append({name + QStringLiteral(" \u00B7 ") + (days == 1 ? "today" : "this week"), 100.0 * double(it.value()) / double(allowed),
                          end, start.secsTo(end),
                          QString("%1 of %2 tokens").arg(UsageHistory::countLabel(it.value()), UsageHistory::countLabel(allowed))});
        }
        std::stable_sort(tiers.begin(), tiers.end(), [](const QuotaTier &a, const QuotaTier &b) { return a.used > b.used; });
        reading.tiers += tiers;
    }
    return reading.tiers.isEmpty() ? std::nullopt : std::optional(reading);
}

QString Usage::agentName(const QString &agent)
{
    return agent == "codex" ? "Codex" : agent == "agy" ? "Antigravity" : agent == "pi" ? "pi" : "Claude";
}

QString Usage::title(const UsageReading &reading)
{
    const QString agent = agentName(reading.agent);
    return reading.login.isEmpty() ? agent : agent + QStringLiteral(" \u00B7 ") + reading.login;
}

QList<UsageReading> Usage::distinct(const QList<UsageReading> &readings)
{
    QList<UsageReading> kept;
    for (const UsageReading &reading : readings) {
        const auto same = std::find_if(kept.begin(), kept.end(), [&reading](const UsageReading &other) {
            return reading.accountId.size() > 1 && other.agent == reading.agent && other.accountId == reading.accountId;
        });
        if (same == kept.end())
            kept.append(reading);
        else if (same->tiers.isEmpty() && !reading.tiers.isEmpty())
            *same = reading;
    }
    static const QStringList order{"claude", "codex", "agy", "pi"};
    std::stable_sort(kept.begin(), kept.end(), [](const UsageReading &a, const UsageReading &b) {
        return order.indexOf(a.agent) < order.indexOf(b.agent);
    });
    return kept;
}

std::pair<const QuotaTier *, const QuotaTier *> Usage::shortAndLong(const UsageReading &reading)
{
    const QuotaTier *first = nullptr, *next = nullptr;
    for (const QuotaTier &tier : reading.tiers) {
        if (!first || tier.windowSecs < first->windowSecs)
            first = &tier;
    }
    for (const QuotaTier &tier : reading.tiers) {
        if (tier.windowSecs > first->windowSecs && (!next || tier.windowSecs < next->windowSecs))
            next = &tier;
    }
    return {first, next};
}

QString Usage::shortWindow(const QuotaTier &tier)
{
    const qint64 hours = tier.windowSecs / 3600;
    return hours <= 0 ? QString() : hours % 24 ? QString("%1h").arg(hours) : QString("%1d").arg(hours / 24);
}
