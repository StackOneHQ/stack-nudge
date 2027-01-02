#include "slack.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

namespace {

constexpr int stopCooldownSecs = 15 * 60;

// Only a bot's: a user token can only post as you, and Slack doesn't notify you
// of your own messages.
QString botToken(const QString &text)
{
    const QString token = text.trimmed();
    static const QRegularExpression form("^xoxb-[A-Za-z0-9-]{6,}$");
    return form.match(token).hasMatch() ? token : QString();
}

// U for most accounts, W on Enterprise Grid.
QString memberId(const QString &text)
{
    const QString id = text.trimmed();
    static const QRegularExpression form("^[UW][A-Z0-9]{6,}$");
    return form.match(id).hasMatch() ? id : QString();
}

// Otherwise a command with <!channel> in it would be a mention.
QString escaped(QString text)
{
    return text.replace(u'&', "&amp;").replace(u'<', "&lt;").replace(u'>', "&gt;");
}

QString explained(const QString &error)
{
    if (error == "invalid_auth" || error == "token_revoked" || error == "account_inactive")
        return QStringLiteral("Slack rejected the bot token. Paste a new one.");
    if (error == "missing_scope" || error == "not_allowed_token_type")
        return QStringLiteral("The bot token needs the chat:write scope.");
    if (error == "channel_not_found")
        return QStringLiteral("Slack doesn't know that member ID.");
    return error.isEmpty() ? QStringLiteral("Slack's answer made no sense.") : QStringLiteral("Slack said: %1").arg(error);
}

}

Slack::Setup Slack::readSetup(const QString &pasted)
{
    const QJsonObject json = QJsonDocument::fromJson(pasted.toUtf8()).object();
    if (!json.isEmpty())
        return {botToken(json["bot_token"].toString()), memberId(json["member_id"].toString())};
    return {botToken(pasted), memberId(pasted)};
}

bool Slack::shouldSend(const NudgeEvent &event, bool isReminder, bool isSessionMuted, const Rules &rules, qint64 idleSecs)
{
    if (!rules.enabled || isSessionMuted || event.isFeed() || event.kind == NudgeEvent::Kind::Other)
        return false;
    if (event.kind == NudgeEvent::Kind::Stop && !rules.onStop)
        return false;
    // A prompt that earned a reminder was missed, even if you're back.
    return isReminder || rules.idleMinutes <= 0 || idleSecs >= rules.idleMinutes * 60;
}

QString Slack::text(const NudgeEvent &event, const QString &name, bool withDetail, bool isReminder, int folded)
{
    const QString who = name.isEmpty() ? event.title : QStringLiteral("%1 in %2").arg(event.title, name);
    QString line;
    if (event.kind == NudgeEvent::Kind::Permission)
        line = who + (isReminder ? QStringLiteral(" is still waiting for permission") : QStringLiteral(" needs permission"));
    else if (folded > 0)
        line = QStringLiteral("%1 finished a turn \u00B7 %2 more while you were away").arg(who).arg(folded);
    else
        line = who + QStringLiteral(" finished a turn");
    return escaped(withDetail && !event.message.isEmpty() ? line + u'\n' + event.message : line);
}

std::optional<int> Slack::StopLimit::allow(const QDateTime &now)
{
    if (m_lastSent.isValid() && m_lastSent.secsTo(now) < stopCooldownSecs) {
        ++m_heldBack;
        return std::nullopt;
    }
    m_lastSent = now;
    return std::exchange(m_heldBack, 0);
}

void Slack::StopLimit::seen(qint64 idleSecs, int idleMinutes, const QDateTime &now)
{
    // With "always" there's no away to come back from.
    if (idleMinutes <= 0 || idleSecs >= idleMinutes * 60) {
        m_presentSince = {};
        return;
    }
    if (!m_presentSince.isValid())
        m_presentSince = now;
    m_lastSent = {};
    if (m_presentSince.secsTo(now) >= idleMinutes * 60)
        m_heldBack = 0;
}

QString Slack::problem(const QByteArray &answer)
{
    const QJsonObject json = QJsonDocument::fromJson(answer).object();
    return json["ok"].toBool() ? QString() : explained(json["error"].toString());
}

Slack::Member Slack::readMember(const QByteArray &answer)
{
    const QJsonObject json = QJsonDocument::fromJson(answer).object();
    const QString error = json["error"].toString();
    if (error == "users_not_found")
        return {{}, {}, QStringLiteral("Nobody in Slack has your git email. Paste your member ID instead.")};
    if (error == "missing_scope" || error == "not_allowed_token_type")
        return {{}, {}, QStringLiteral("The bot can't look people up. Paste your member ID instead.")};
    const QJsonObject user = json["user"].toObject();
    const QString id = memberId(user["id"].toString());
    if (!json["ok"].toBool() || id.isEmpty())
        return {{}, {}, explained(error)};
    const QJsonObject profile = user["profile"].toObject();
    for (const QJsonValue &name : {profile["display_name"], profile["real_name"], user["real_name"], user["name"]}) {
        if (!name.toString().isEmpty())
            return {id, name.toString(), {}};
    }
    return {id, id, {}};
}
