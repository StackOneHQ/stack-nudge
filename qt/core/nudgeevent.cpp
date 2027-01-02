#include "nudgeevent.h"

#include "agentquestion.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QUrl>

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

QString NudgeEvent::sourceLabel() const
{
    return source == "github" ? "GitHub" : source == "calendar" ? "Calendar" : source == "script" ? "Script" : QString();
}

QString NudgeEvent::chip() const
{
    QString label = sourceLabel();
    if (!repo.isEmpty())
        label += QStringLiteral(" \u00B7 ") + projectName(repo) + (pull ? u'#' + QString::number(pull) : QString());
    return label;
}

QString NudgeEvent::webUrl(const QString &url)
{
    const QUrl parsed(url, QUrl::StrictMode);
    const bool web = (parsed.scheme() == "https" || parsed.scheme() == "http") && !parsed.host().isEmpty();
    return web ? url : QString();
}

QString NudgeEvent::severityName(Severity severity)
{
    return severity == Severity::Alert ? "alert" : severity == Severity::Action ? "action" : "info";
}

NudgeEvent::Severity NudgeEvent::severityFrom(const QString &name)
{
    return name == "alert" ? Severity::Alert : name == "action" ? Severity::Action : Severity::Info;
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
    const QString source = json["source"].toString();
    if (source == "github" || source == "calendar" || source == "script") {
        event.source = source;
        event.kind = Kind::Other;
        event.tag = json["tag"].toString().trimmed();
        event.severity = severityFrom(json["severity"].toString());
        event.url = webUrl(json["url"].toString());
        event.repo = json["repo"].toString();
        event.pull = json["pr"].toInt();
        event.key = json["key"].toString();
        for (const QJsonValue &value : json["members"].toArray()) {
            const QJsonObject member = value.toObject();
            const double memberAt = member["timestamp"].toDouble();
            if (event.members.size() < maxMembers && member["message"].isString())
                event.members.append({member["title"].toString(event.title), member["message"].toString(),
                                      webUrl(member["url"].toString()),
                                      memberAt > 0 ? QDateTime::fromMSecsSinceEpoch(qint64(memberAt * 1000)) : event.timestamp});
        }
        return event;
    }
    event.terminalPid = pidFrom(json[QLatin1String("terminal_pid")]);
    event.tabPid = pidFrom(json[QLatin1String("tab_pid")]);
    event.tty = json[QLatin1String("tty")].toString();
    event.tmux = json["tmux"].toString();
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
