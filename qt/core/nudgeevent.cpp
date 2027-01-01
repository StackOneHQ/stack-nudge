#include "nudgeevent.h"

#include "agentquestion.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

#include <limits>

namespace {

quint32 pidFrom(const QJsonValue &value)
{
    const double raw = value.toDouble();
    return raw > 0 && raw <= std::numeric_limits<quint32>::max() ? quint32(raw) : 0;
}

}

bool NudgeEvent::isPending() const
{
    if (kind == Kind::Permission)
        return isBlocking || !isRead;
    return asksQuestion || !isRead;
}

QString NudgeEvent::projectName(const QString &path)
{
    static const QRegularExpression separator(QStringLiteral("[/\\\\]+"));
    const QStringList parts = path.split(separator, Qt::SkipEmptyParts);
    return parts.isEmpty() ? QString() : parts.last();
}

std::optional<NudgeEvent> NudgeEvent::parse(const QByteArray &line)
{
    const QJsonObject json = QJsonDocument::fromJson(line).object();
    for (const char *required : {"agent", "event", "title", "message"}) {
        if (!json.value(QLatin1String(required)).isString())
            return std::nullopt;
    }

    NudgeEvent event;
    event.agent = json[QLatin1String("agent")].toString();
    const QString kind = json[QLatin1String("event")].toString();
    event.kind = kind == QLatin1String("stop") ? Kind::Stop
        : kind == QLatin1String("permission") ? Kind::Permission : Kind::Other;
    event.title = json[QLatin1String("title")].toString();
    event.message = json[QLatin1String("message")].toString();
    event.projectPath = json[QLatin1String("project_path")].toString();
    event.sessionId = json[QLatin1String("claude_session_id")].toString();
    event.distro = json[QLatin1String("wsl_distro")].toString();
    const double at = json[QLatin1String("timestamp")].toDouble();
    event.timestamp = at > 0 ? QDateTime::fromMSecsSinceEpoch(qint64(at * 1000)) : QDateTime::currentDateTime();
    event.terminalPid = pidFrom(json[QLatin1String("terminal_pid")]);
    event.tabPid = pidFrom(json[QLatin1String("tab_pid")]);
    event.isBlocking = event.kind == Kind::Permission && json[QLatin1String("has_action_button")].toBool();
    if (event.kind == Kind::Stop) {
        const QString question = AgentQuestion::question(json[QLatin1String("last_message")].toString());
        if (!question.isEmpty()) {
            event.asksQuestion = true;
            event.message = question;
        }
    }
    return event;
}
