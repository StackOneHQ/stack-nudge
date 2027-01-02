#pragma once

#include "usagehistory.h"

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>
#include <QStringList>

#include <optional>

// One limit: how much of it is used and when it starts over.
struct QuotaTier
{
    QString name;
    double used = 0;            // percent
    QDateTime resetsAt;         // invalid when not reported
    qint64 windowSecs = 0;      // 0 when not reported
    QString detail = {};        // "1.2M of 1.5M tokens"

    // How far through its window the clock is, 0 to 1; -1 when unknown.
    double elapsed(const QDateTime &now) const;
    // "22% ahead of pace" when use leads the clock by 5 points or more.
    QString paceWarning(const QDateTime &now) const;
    // "in 2h 5m · Jan 2 at 12:30am"
    QString resetLabel(const QDateTime &now) const;
};

// What one login has used.
struct UsageReading
{
    QString agent;              // claude, codex, agy or pi
    QString place;              // the distro, or this computer
    QString accountId;
    QString account;            // "me@example.com · Acme"
    QString plan;
    QList<QuotaTier> tiers;
    QString problem;            // why there are no tiers
    QDateTime measuredAt;
    QString login = {};         // which, when it isn't the usual one
};

// Everything here comes from the vendors' own command-line tools, run where
// you're signed in. StackNudge never reads a token.
namespace Usage {

// `folder` is another login's, as Logins finds them; empty for the usual one.
QByteArray claudeScript(bool withPlan, const QString &folder = {});
UsageReading parseClaude(const QByteArray &output, const QDateTime &now);
// The text of `claude /usage`.
QList<QuotaTier> parseClaudeText(const QString &text, const QDateTime &now);
// "Jan 2, 12:30am (Europe/London)", or " at " for the comma.
QDateTime parseReset(const QString &text, const QDateTime &now);

// Starts `codex app-server`, which answers JSON-RPC lines.
QString codexCommand(const QString &folder = {});
QByteArray codexRequests();
// False until every answer is in `output`.
bool parseCodex(const QByteArray &output, const QDateTime &now, UsageReading &reading);

// `agy usage`, which is newer than some copies of agy. One without it would take
// the word for a prompt, so its help is asked first.
QByteArray agyScript();
bool agyHasUsage(const QByteArray &help);
QStringList agyArguments();
// Nothing when agy is signed out or couldn't say.
std::optional<UsageReading> parseAgy(const QByteArray &output, const QDateTime &now);

// pi has no limits of its own, so its tokens are held against a budget you set:
// one a day for models that cost money, one for local ones, and seven times that
// a week. 0 is no budget.
struct PiBudget { qint64 paid = 0, local = 0; };
inline constexpr int piDays = 8;    // a whole week, and the hour a clock change adds
std::optional<UsageReading> piReading(const QList<TokenTurn> &collapsed, const PiBudget &budget, const QDateTime &now,
                                      Qt::DayOfWeek weekStart);

// "Claude", "Codex", "Antigravity" or "pi".
QString agentName(const QString &agent);

// The two limits the widget has room for: the shortest, which runs out first,
// and the next longer one; of several as long, the first. Either is null when there's none.
std::pair<const QuotaTier *, const QuotaTier *> shortAndLong(const UsageReading &reading);
// "5h" or "7d"; empty when the window isn't known.
QString shortWindow(const QuotaTier &tier);

// "Claude", or "Claude · work" for another login.
QString title(const UsageReading &reading);

// One reading per account, for a login used in Windows and in WSL. Claude and
// Codex come first.
QList<UsageReading> distinct(const QList<UsageReading> &readings);

}
