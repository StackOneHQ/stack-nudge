#include "hookpayload.h"

#include <QDateTime>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSet>

namespace {

constexpr int contextLength = 60;
constexpr int lastMessageLength = 2000;

QString firstLine(const QString &text)
{
    return text.left(contextLength).section(QLatin1Char('\n'), 0, 0);
}

QString fileName(const QString &path)
{
    static const QRegularExpression separator(QStringLiteral("[/\\\\]"));
    return path.section(separator, -1);
}

}

HookPayload::HookPayload(const QString &agent, const QString &event, const QByteArray &json)
    : m_agent(agent), m_event(event), m_json(QJsonDocument::fromJson(json).object())
{
}

QString HookPayload::field(const QString &name) const
{
    return m_json.value(name).toString();
}

bool HookPayload::isBlockable() const
{
    if (m_event != QLatin1String("permission"))
        return false;
    if (m_agent != QLatin1String("claude-code") && m_agent != QLatin1String("codex"))
        return false;
    const QString tool = field(QStringLiteral("tool_name"));
    if (tool.isEmpty())
        return false;
    const bool isQuestion = tool == QLatin1String("AskUserQuestion") || tool == QLatin1String("ExitPlanMode");
    return !(m_agent == QLatin1String("claude-code") && isQuestion);
}

QString HookPayload::agentLabel(const QString &agent)
{
    if (agent == QLatin1String("claude-code")) return QStringLiteral("Claude Code");
    if (agent == QLatin1String("cursor"))      return QStringLiteral("Cursor");
    if (agent == QLatin1String("gemini"))      return QStringLiteral("Gemini");
    if (agent == QLatin1String("codex"))       return QStringLiteral("Codex");
    if (agent == QLatin1String("agy") || agent.startsWith(QLatin1String("antigravity")))
        return QStringLiteral("Antigravity");
    return agent;
}

// Keyed on agent_id: Claude Code also sets agent_type on the main thread of a
// session started with `--agent`.
QString HookPayload::subagentLabel() const
{
    if (m_agent != QLatin1String("claude-code") && m_agent != QLatin1String("codex"))
        return {};
    if (field(QStringLiteral("agent_id")).isEmpty())
        return {};
    QString type = field(QStringLiteral("agent_type")).section(QLatin1Char(':'), -1);
    if (type.size() > 24)
        type = type.left(23) + QChar(0x2026);
    return type.isEmpty() ? QStringLiteral("subagent") : type;
}

QString HookPayload::title() const
{
    const QString subagent = subagentLabel();
    const QString label = agentLabel(m_agent);
    return subagent.isEmpty() ? label : label + QStringLiteral(" \u00B7 ") + subagent;
}

QString HookPayload::permissionContext() const
{
    const QString tool = field(QStringLiteral("tool_name"));
    const QJsonValue input = m_json.value(QLatin1String("tool_input"));

    if (tool == QLatin1String("Bash"))
        return firstLine(input[QLatin1String("command")].toString());

    if (tool == QLatin1String("Write") || tool == QLatin1String("Edit") || tool == QLatin1String("MultiEdit")) {
        const QString file = fileName(input[QLatin1String("file_path")].toString());
        return file.isEmpty() ? tool : tool + QStringLiteral(": ") + file;
    }

    if (tool == QLatin1String("apply_patch")) {
        QString patch = input.toString();
        if (patch.isEmpty()) patch = input[QLatin1String("input")].toString();
        if (patch.isEmpty()) patch = input[QLatin1String("patch")].toString();
        static const QRegularExpression target(QStringLiteral("^\\*\\*\\* (?:Add|Update|Delete) File: (.+)$"),
                                               QRegularExpression::MultilineOption);
        const auto match = target.match(patch);
        return match.hasMatch() ? tool + QStringLiteral(": ") + fileName(match.captured(1).trimmed()) : tool;
    }

    if (tool == QLatin1String("AskUserQuestion")) {
        const QString question = firstLine(input[QLatin1String("questions")][0][QLatin1String("question")].toString());
        return question.isEmpty() ? QStringLiteral("Needs your input") : question;
    }
    return tool;
}

QString HookPayload::message() const
{
    if (m_event != QLatin1String("permission"))
        return QStringLiteral("Done");
    const QString context = permissionContext();
    return context.isEmpty() ? QStringLiteral("Waiting for your approval") : context;
}

bool HookPayload::backgroundSubagentPending(const QByteArray &transcript) const
{
    if (m_agent != QLatin1String("claude-code") || m_event != QLatin1String("stop"))
        return false;

    static const QRegularExpression notified(QStringLiteral("<tool-use-id>\\s*([^<\\s]+)\\s*</tool-use-id>"));
    QSet<QString> completed;
    QStringList latestLaunches;
    for (const QByteArray &line : transcript.split('\n')) {
        if (line.contains("task-notification")) {
            auto matches = notified.globalMatch(QString::fromUtf8(line));
            while (matches.hasNext())
                completed.insert(matches.next().captured(1));
        }
        const QJsonObject record = QJsonDocument::fromJson(line).object();
        const QJsonObject message = record.value(QLatin1String("message")).isObject()
            ? record.value(QLatin1String("message")).toObject() : record;
        QStringList launches;
        bool sawToolUse = false;
        const QJsonArray content = message.value(QLatin1String("content")).toArray();
        for (const QJsonValue &block : content) {
            if (block[QLatin1String("type")].toString() != QLatin1String("tool_use"))
                continue;
            sawToolUse = true;
            const QString name = block[QLatin1String("name")].toString();
            const QString id = block[QLatin1String("id")].toString();
            if ((name == QLatin1String("Task") || name == QLatin1String("Agent")) && !id.isEmpty())
                launches.append(id);
        }
        if (sawToolUse)
            latestLaunches = launches;
    }
    for (const QString &id : latestLaunches) {
        if (!completed.contains(id))
            return true;
    }
    return false;
}

QJsonObject HookPayload::toWire(const QString &fallbackProject) const
{
    QJsonObject out{
        {QStringLiteral("agent"), m_agent},
        {QStringLiteral("event"), m_event},
        {QStringLiteral("title"), title()},
        {QStringLiteral("message"), message()},
        {QStringLiteral("timestamp"), QDateTime::currentMSecsSinceEpoch() / 1000.0},
        {QStringLiteral("has_action_button"), isBlockable()},
    };
    const auto put = [&out](const char *key, const QString &value) {
        if (!value.isEmpty())
            out.insert(QLatin1String(key), value);
    };
    // The payload's cwd, not ours: a hook started from WSL doesn't reliably
    // get a Windows working directory that means anything.
    const QString cwd = field(QStringLiteral("cwd"));
    put("project_path", cwd.isEmpty() ? fallbackProject : cwd);
    put("claude_session_id", field(QStringLiteral("session_id")));
    put("transcript_path", field(QStringLiteral("transcript_path")));
    if (m_event == QLatin1String("stop")
        && field(QStringLiteral("hook_event_name")) != QLatin1String("SubagentStop"))
        put("last_message", field(QStringLiteral("last_assistant_message")).right(lastMessageLength));
    return out;
}

bool HookPayload::isHeadless(const QString &agent, const QString &entrypoint)
{
    return agent.startsWith(QLatin1String("claude")) && entrypoint.startsWith(QLatin1String("sdk-"));
}

QString HookPayload::windowsPath(const QString &path, const QString &distro)
{
    if (distro.isEmpty() || !path.startsWith(QLatin1Char('/')))
        return path;
    // wsl$ rather than wsl.localhost, which Windows 10 doesn't have.
    QString rest = path;
    return QStringLiteral("\\\\wsl$\\") + distro + rest.replace(QLatin1Char('/'), QLatin1Char('\\'));
}
