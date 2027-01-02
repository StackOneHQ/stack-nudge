#include "hooksetup.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

#include <optional>

namespace {

// Gemini and Antigravity count in milliseconds, the others in seconds.
struct Hook { const char *event; const char *argument; int timeout; };

QList<Hook> hooksFor(const QString &agent)
{
    if (agent == "gemini" || agent == "antigravity")
        return {{"AfterAgent", "stop", 30'000}, {"Notification", "permission", 30'000}};
    if (agent == "cursor")
        return {{"stop", "stop", 0}};
    return {{"Stop", "stop", 30}, {"PermissionRequest", "permission", 600}};
}

// Cursor lists its commands directly. The others group them by what they match.
bool isFlat(const QString &agent)
{
    return agent == "cursor";
}

QString command(const QString &program, const QString &agent, const Hook &hook)
{
    // Gemini runs hooks with PowerShell on Windows, where a quoted path on its
    // own is only text.
    const bool needsCall = program.startsWith(u'"') && program.mid(2, 1) == ":" && (agent == "gemini" || agent == "antigravity");
    return (needsCall ? "& " : "") + program + u' ' + agent + u' ' + QLatin1String(hook.argument);
}

// Only a plain run of our program: a wrapper or a redirect around it is the
// user's own.
bool isOurs(const QString &command, const QString &agent)
{
    static const QRegularExpression pattern(
        "^(?:& )?(?:WSLENV=\"[^\"]*\" )?(['\"]?)[^'\"|;&<>]*stack-nudge-hook(?:\\.exe)?\\1 (\\S+) [a-z]+$");
    return pattern.match(command).captured(2) == agent;
}

// nullopt when the file isn't JSON we understand. No file, or an empty one, is
// an empty object.
std::optional<QJsonObject> read(const QByteArray &file, const QString &agent)
{
    if (file.trimmed().isEmpty())
        return QJsonObject();
    const QJsonDocument document = QJsonDocument::fromJson(file);
    if (!document.isObject())
        return std::nullopt;
    const QJsonValue all = document["hooks"];
    if (!all.isUndefined() && !all.isObject())
        return std::nullopt;
    const QList<Hook> hooks = hooksFor(agent);
    for (const Hook &hook : hooks) {
        const QJsonValue entries = all[QLatin1String(hook.event)];
        if (entries.isUndefined())
            continue;
        if (!entries.isArray())
            return std::nullopt;
        const QJsonArray list = entries.toArray();
        for (const QJsonValue &entry : list) {
            if (!entry.isObject())
                return std::nullopt;
        }
    }
    return document.object();
}

QJsonArray without(const QJsonArray &entries, const QString &agent)
{
    QJsonArray kept;
    for (const QJsonValue &value : entries) {
        QJsonObject entry = value.toObject();
        if (isFlat(agent)) {
            if (!isOurs(entry["command"].toString(), agent))
                kept.append(value);
            continue;
        }
        const QJsonArray commands = entry["hooks"].toArray();
        QJsonArray others;
        for (const QJsonValue &one : commands) {
            if (!isOurs(one["command"].toString(), agent))
                others.append(one);
        }
        if (others.size() == commands.size()) {
            kept.append(value);
        } else if (!others.isEmpty()) {
            entry.insert("hooks", others);
            kept.append(entry);
        }
    }
    return kept;
}

// What hooks/pi/stack-nudge.ts does on a Mac, less the tmux part. Nothing that
// goes wrong in it may reach the session.
QByteArray extension(const QString &program)
{
    // cmd takes an unquoted / for an option.
    const QString quoted = program.startsWith(u'"') || program.startsWith("WSLENV=") ? program : u'"' + program + u'"';
    const QByteArray command = QJsonDocument(QJsonArray{quoted + " pi stop"}).toJson(QJsonDocument::Compact);
    return R"TS(// Tells StackNudge when pi is done. Made by stack-nudge, which replaces it:
// changes here are lost.
import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { spawn } from "node:child_process";
import { basename } from "node:path";

const [command] = )TS" + command + R"TS(;

const sessionId = (file: string | undefined): string | undefined =>
  file && basename(file, ".jsonl").replace(/^[^_]*_/, "");

export default function (pi: ExtensionAPI): void {
  pi.on("agent_settled", async (_event, ctx) => {
    if (!ctx.isIdle()) return;
    try {
      const file = ctx.sessionManager?.getSessionFile();
      const child = spawn(command, { shell: true, windowsHide: true, stdio: ["pipe", "ignore", "ignore"] });
      child.on("error", () => {});
      child.stdin?.on("error", () => {});
      child.stdin?.end(JSON.stringify({
        hook_event_name: "stop",
        session_id: sessionId(file),
        transcript_path: file,
        cwd: process.cwd(),
      }));
      child.unref();
    } catch {
      // pi carries on without a nudge
    }
  });
}
)TS";
}

QByteArray edited(const QByteArray &file, const QString &agent, const QString &program)
{
    auto root = read(file, agent);
    if (!root)
        return {};
    QJsonObject all = (*root)["hooks"].toObject();
    const QList<Hook> hooks = hooksFor(agent);
    for (const Hook &hook : hooks) {
        QJsonArray entries = without(all[QLatin1String(hook.event)].toArray(), agent);
        if (!program.isEmpty() && isFlat(agent)) {
            entries.append(QJsonObject{{"type", "command"}, {"command", command(program, agent, hook)}});
        } else if (!program.isEmpty()) {
            entries.append(QJsonObject{
                {"matcher", ""},
                {"hooks", QJsonArray{QJsonObject{{"type", "command"}, {"timeout", hook.timeout},
                                                 {"command", command(program, agent, hook)}}}}});
        }
        if (entries.isEmpty())
            all.remove(QLatin1String(hook.event));
        else
            all.insert(QLatin1String(hook.event), entries);
    }
    if (all.isEmpty())
        root->remove("hooks");
    else
        root->insert("hooks", all);
    return QJsonDocument(*root).toJson();
}

}

HookSetup::State HookSetup::state(const QByteArray &file, const QString &agent, const QString &program)
{
    if (isWholeFile(agent)) {
        return file.trimmed().isEmpty() ? State::Missing : file == extension(program) ? State::Connected
             : file.contains("stack-nudge") ? State::Outdated : State::Unreadable;
    }
    const auto root = read(file, agent);
    if (!root)
        return State::Unreadable;
    qsizetype ours = 0;
    qsizetype current = 0;
    const QList<Hook> hooks = hooksFor(agent);
    for (const Hook &hook : hooks) {
        const QJsonArray entries = (*root)["hooks"][QLatin1String(hook.event)].toArray();
        for (const QJsonValue &entry : entries) {
            const QJsonArray commands = isFlat(agent) ? QJsonArray{entry} : entry["hooks"].toArray();
            for (const QJsonValue &one : commands) {
                const QString text = one["command"].toString();
                ours += isOurs(text, agent);
                current += text == command(program, agent, hook);
            }
        }
    }
    return ours == 0 ? State::Missing : ours == hooks.size() && current == hooks.size() ? State::Connected : State::Outdated;
}

QByteArray HookSetup::connected(const QByteArray &file, const QString &agent, const QString &program)
{
    if (isWholeFile(agent))
        return state(file, agent, program) == State::Unreadable ? QByteArray() : extension(program);
    return edited(file, agent, program);
}

QByteArray HookSetup::disconnected(const QByteArray &file, const QString &agent)
{
    return isWholeFile(agent) ? QByteArray() : edited(file, agent, {});
}

bool HookSetup::isWholeFile(const QString &agent)
{
    return agent == "pi";
}

// Forward slashes: agents on Windows run hooks through Git Bash when it's there.
QString HookSetup::localProgram(const QString &exe)
{
    QString path = exe;
    path.replace(u'\\', u'/');
    return path.contains(u' ') ? u'"' + path + u'"' : path;
}

// WSLENV carries these two variables into a Windows program.
QString HookSetup::wslProgram(const QString &exe)
{
    return "WSLENV=\"$WSLENV:WSL_DISTRO_NAME:CLAUDE_CODE_ENTRYPOINT\" "
        + (exe.contains(u' ') || exe.contains(u'(') ? u'\'' + exe + u'\'' : exe);
}
