#pragma once

#include "nudgeevent.h"

#include <QByteArray>
#include <QDateTime>
#include <QString>

#include <optional>

// Which nudges become a Slack message and what it says. By and large it's for
// when you aren't at the computer, so the global mute doesn't apply: that means
// "not here".
namespace Slack {

// Either half of the setup or both: a bot token, a member ID, or JSON with
// "bot_token" and "member_id". Empty for what wasn't there.
struct Setup
{
    QString token;
    QString member;
    bool isEmpty() const { return token.isEmpty() && member.isEmpty(); }
};
Setup readSetup(const QString &pasted);

struct Rules
{
    bool enabled = false;
    bool onStop = false;
    int idleMinutes = 5;        // 0 is always
};
bool shouldSend(const NudgeEvent &event, bool isReminder, bool isSessionMuted, const Rules &rules, qint64 idleSecs);

// `name` is the session's. The message itself is left out unless asked for: a
// command line can hold paths and secrets, and this leaves the computer.
QString text(const NudgeEvent &event, const QString &name, bool withDetail, bool isReminder, int folded = 0);

// Finished turns go out at most every 15 minutes while you're away; the next one
// says how many it stands for. Permission prompts aren't limited.
class StopLimit
{
public:
    // How many were held back since the last one, or nothing to hold this one.
    std::optional<int> allow(const QDateTime &now);
    // Called every few seconds. Being back at the computer starts the wait
    // over. Staying longer than the idle time also forgets what was held back;
    // less than that could be one bump of the mouse.
    void seen(qint64 idleSecs, int idleMinutes, const QDateTime &now);

private:
    QDateTime m_lastSent;
    QDateTime m_presentSince;
    int m_heldBack = 0;
};

// What went wrong, from chat.postMessage's answer; empty when it was sent.
// Slack answers 200 either way.
QString problem(const QByteArray &answer);

struct Member
{
    QString id;
    QString name;
    QString problem;
};
// From users.lookupByEmail's answer.
Member readMember(const QByteArray &answer);

}
