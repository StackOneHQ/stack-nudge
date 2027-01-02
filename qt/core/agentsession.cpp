#include "agentsession.h"

#include "eventstore.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>
#include <QSet>

#include <algorithm>

namespace {

constexpr int dormantAfterSecs = 24 * 60 * 60;
constexpr int finishedRetentionSecs = 30;

QString baseName(const QString &path)
{
    static const QRegularExpression separator("[/\\\\]");
    QString name = path.section(separator, -1).toLower();
    if (name.endsWith(".exe"))
        name.chop(4);
    return name;
}

QString tokenLabel(qint64 count)
{
    if (count >= 1'000'000) return QString::number(count / 1e6, 'f', 1) + "M";
    if (count >= 1'000)     return QString::number(qRound64(count / 1e3)) + "K";
    return QString::number(count);
}

// "claude-haiku-4-5-20251001" is "haiku-4-5".
QString modelLabel(QString model)
{
    static const QRegularExpression date("-2\\d+$");
    if (model.startsWith("claude-"))
        model.remove(0, 7);
    return model.remove(date);
}

int sortRank(const AgentSession &session, const QDateTime &now)
{
    return session.isFinished() ? 2 : session.isDormant(now) ? 1 : 0;
}

}

bool AgentSession::isDormant(const QDateTime &now) const
{
    return !isFinished() && lastActivity.isValid() && lastActivity.secsTo(now) > dormantAfterSecs;
}

bool AgentSession::isStalled(const QDateTime &now, int minutes) const
{
    return minutes > 0 && !isFinished() && status == "busy" && lastActivity.isValid()
        && lastActivity.secsTo(now) >= minutes * 60 && !isDormant(now);
}

bool AgentSession::owns(const NudgeEvent &event) const
{
    if (AgentSessions::canonicalAgent(event.agent) != agent)
        return false;
    if (!sessionId.isEmpty() && !event.sessionId.isEmpty())
        return sessionId == event.sessionId;
    return path == event.projectPath;
}

QString AgentSession::projectName() const
{
    return NudgeEvent::projectName(path);
}

QString AgentSession::displayPath() const
{
    if (path.isEmpty())
        return QString("pid %1").arg(pid);
    if (!home.isEmpty() && (path == home || path.startsWith(home + u'/') || path.startsWith(home + u'\\')))
        return u'~' + path.mid(home.size());
    return path;
}

QString AgentSession::contextLabel() const
{
    if (contextTokens <= 0)
        return {};
    const QString tokens = tokenLabel(contextTokens) + " tokens";
    return model.isEmpty() ? tokens : tokens + QStringLiteral(" \u00B7 ") + modelLabel(model);
}

QString AgentSession::statusLabel(const QDateTime &now) const
{
    if (isFinished())
        return "ended " + EventStore::ageLabel(finishedAt, now);
    const QString head = isDormant(now) ? "dormant" : status.isEmpty() ? "active" : status;
    return lastActivity.isValid() ? head + QStringLiteral(" \u00B7 ") + EventStore::ageLabel(lastActivity, now) : head;
}

QString AgentSessions::canonicalAgent(const QString &agent)
{
    return agent == "claude-code" ? "claude" : agent.startsWith("antigravity") ? "agy" : agent;
}

QString AgentSessions::detectAgent(const QStringList &arguments)
{
    if (arguments.isEmpty())
        return {};
    static const QStringList agents{"claude", "codex", "gemini", "agy", "pi"};
    qsizetype script = 0;
    QString agent = baseName(arguments.first());
    if (agent == "node" || agent == "bun" || agent == "deno") {
        // npm installs run as `node …/bin/codex` or `node …/gemini-cli/…`.
        static const QRegularExpression name("[/\\\\@](claude|codex|gemini|agy|antigravity|pi(?=-coding-agent))"
                                             "(-code|-cli|-coding-agent)?(\\.js|[/\\\\]|$)");
        agent.clear();
        for (qsizetype i = 1; i < arguments.size() && agent.isEmpty(); ++i) {
            if (arguments[i].startsWith(u'-'))
                continue;
            agent = canonicalAgent(name.match(arguments[i]).captured(1));
            script = i;
            break;
        }
    }
    if (!agents.contains(agent))
        return {};
    // By exact argument: a flag's value can come before the subcommand
    // (`codex -c key=value app-server`).
    static const QSet<QString> helpers{"daemon", "bg-pty-host", "bg-spare", "--bg-pty-host", "--bg-spare",
                                       "app-server", "mcp-server", "mcp"};
    for (qsizetype i = script + 1; i < arguments.size(); ++i) {
        if (helpers.contains(arguments[i]))
            return {};
    }
    return agent;
}

bool AgentSessions::applySidecar(AgentSession &session, const QByteArray &json)
{
    const QJsonObject sidecar = QJsonDocument::fromJson(json).object();
    if (sidecar["entrypoint"].toString().startsWith("sdk-"))
        return false;
    session.sessionId = sidecar["sessionId"].toString();
    session.status = sidecar["status"].toString();
    const double updated = sidecar["updatedAt"].toDouble();
    if (updated > 0)
        session.lastActivity = QDateTime::fromMSecsSinceEpoch(qint64(updated));
    // Claude Code makes a name up for every session; those say nothing the
    // folder doesn't.
    static const QSet<QString> generated{"derived", "default", "auto", "generated"};
    const QString name = sidecar["name"].toString().trimmed();
    if (name != "main-agent" && !generated.contains(sidecar["nameSource"].toString()))
        session.agentName = name;
    return true;
}

void AgentSessions::applyTranscript(AgentSession &session, const QByteArray &tail)
{
    const QList<QByteArray> lines = tail.split('\n');
    for (auto line = lines.crbegin(); line != lines.crend(); ++line) {
        if (!line->contains("\"usage\""))
            continue;
        const QJsonObject record = QJsonDocument::fromJson(*line).object();
        // A subagent's context isn't the session's.
        if (record["type"].toString() != "assistant" || record["isSidechain"].toBool())
            continue;
        const QJsonObject message = record["message"].toObject();
        const QJsonObject usage = message["usage"].toObject();
        const qint64 tokens = usage["input_tokens"].toInteger() + usage["cache_creation_input_tokens"].toInteger()
            + usage["cache_read_input_tokens"].toInteger();
        // Placeholder turns ("API error") report zero.
        if (tokens <= 0)
            continue;
        session.contextTokens = tokens;
        session.model = message["model"].toString();
        return;
    }
}

void AgentSessions::applyRollout(AgentSession &session, const QByteArray &tail)
{
    const QList<QByteArray> lines = tail.split('\n');
    for (auto line = lines.crbegin(); line != lines.crend(); ++line) {
        const QJsonObject payload = QJsonDocument::fromJson(*line).object()["payload"].toObject();
        const QJsonObject last = payload["info"].toObject()["last_token_usage"].toObject();
        // Reasoning isn't carried into the next turn.
        const qint64 tokens = last["total_tokens"].toInteger() - last["reasoning_output_tokens"].toInteger();
        if (session.contextTokens <= 0 && tokens > 0)
            session.contextTokens = tokens;
        if (session.model.isEmpty())
            session.model = payload["model"].toString();
    }
}

bool ContextAlerts::crossed(const QString &sessionId, qint64 tokens, qint64 threshold)
{
    constexpr qint64 compacted = 20'000;
    if (sessionId.isEmpty() || tokens <= 0)
        return false;
    Seen &seen = m_seen[sessionId];
    if (seen.tokens - tokens >= compacted)
        seen.told = false;
    seen.tokens = tokens;
    if (threshold <= 0 || tokens < threshold)
        return false;
    return !std::exchange(seen.told, true);
}

// Tab-separated lines: H home; P pid, tty, folder, arguments split by \x1f;
// then for that pid J, its session file, and U, recent turns split by \x1f; or
// for Codex R, the id and last useful lines of the rollout it has open.
QByteArray AgentSessions::scanScript()
{
    return R"SH(
d="$HOME/.claude"
printf 'H\t%s\n' "$HOME"
for p in /proc/[0-9]*; do
  [ -O "$p" ] || continue
  a=$(tr '\n\t\0' '  \037' < "$p/cmdline" 2>/dev/null) || continue
  case "$a" in *claude*|*codex*|*gemini*|*antigravity*|*pi-coding-agent*) ;; agy|agy[!a-z]*|*/agy|*/agy[!a-z]*|pi|pi[!a-z]*|*/pi|*/pi[!a-z]*) ;; *) continue ;; esac
  tty=$(readlink "$p/fd/0" 2>/dev/null)
  case "$tty" in /dev/pts/*) ;; *) continue ;; esac
  pid=${p#/proc/}
  printf 'P\t%s\t%s\t%s\t%s\n' "$pid" "$tty" "$(readlink "$p/cwd" | tr '\t' ' ')" "$a"
  case "$a" in *codex*)
    for l in "$p"/fd/*; do
      r=$(readlink "$l" 2>/dev/null)
      case "$r" in */rollout-*.jsonl) ;; *) continue ;; esac
      id=${r%.jsonl}; id=$(printf %s "$id" | tail -c 36)
      printf 'R\t%s\t%s\t' "$pid" "$id"
      tail -c 400000 "$r" | grep -E '"(token_count|turn_context)"' | tail -n 12 | tr '\n' '\037'
      echo
      break
    done ;;
  esac
  f="$d/sessions/$pid.json"
  [ -f "$f" ] || continue
  printf 'J\t%s\t' "$pid"; tr -d '\n' < "$f"; echo
  id=$(sed -n 's/.*"sessionId" *: *"\([0-9a-f-]*\)".*/\1/p' "$f" | head -n 1)
  [ -n "$id" ] || continue
  for t in "$d"/projects/*/"$id.jsonl"; do
    [ -f "$t" ] || continue
    printf 'U\t%s\t' "$pid"
    tail -c 400000 "$t" | grep '"usage"' | grep -v '"isSidechain":true' | tail -n 3 | tr '\n' '\037'
    echo
  done
done
)SH";
}

QList<AgentSession> AgentSessions::parseScan(const QByteArray &output, const QString &distro)
{
    QList<AgentSession> sessions;
    QString home;
    qsizetype current = -1;
    qint64 currentPid = 0;
    for (const QByteArray &line : output.split('\n')) {
        const QList<QByteArray> fields = line.split('\t');
        if (fields.size() < 2)
            continue;
        if (fields[0] == "H") {
            home = QString::fromUtf8(fields[1]);
        } else if (fields[0] == "P" && fields.size() >= 5) {
            AgentSession session;
            session.agent = detectAgent(QString::fromUtf8(fields[4]).split(QChar(0x1f), Qt::SkipEmptyParts));
            session.pid = fields[1].toLongLong();
            session.distro = distro;
            session.home = home;
            session.tty = QString::fromUtf8(fields[2]);
            session.path = QString::fromUtf8(fields[3]);
            // An npm install is two processes, node and the program it starts.
            // What the second says is about the first.
            currentPid = session.pid;
            current = session.agent.isEmpty() ? -1 : sessions.size();
            for (qsizetype i = 0; i < sessions.size() && current >= 0; ++i) {
                if (sessions[i].tty == session.tty && sessions[i].agent == session.agent)
                    current = i;
            }
            if (current == sessions.size())
                sessions.append(session);
        } else if (current >= 0 && fields.size() >= 3 && fields[1].toLongLong() == currentPid) {
            const QByteArray rest = line.mid(fields[0].size() + fields[1].size() + 2);
            if (fields[0] == "J" && !applySidecar(sessions[current], rest)) {
                sessions.removeAt(current);
                current = -1;
            } else if (fields[0] == "U") {
                applyTranscript(sessions[current], QByteArray(rest).replace('\x1f', '\n'));
            } else if (fields[0] == "R" && fields.size() >= 4) {
                sessions[current].sessionId = QString::fromLatin1(fields[2]);
                applyRollout(sessions[current], QByteArray(rest.mid(fields[2].size() + 1)).replace('\x1f', '\n'));
            }
        }
    }
    return sessions;
}

QList<AgentSession> AgentSessions::reconcile(const QList<AgentSession> &previous, const QList<AgentSession> &found,
                                             const QDateTime &now)
{
    QList<AgentSession> next = found;
    for (AgentSession old : previous) {
        const bool running = std::any_of(found.cbegin(), found.cend(),
                                         [&old](const AgentSession &live) { return live.isSameProcess(old); });
        if (running)
            continue;
        if (!old.isFinished())
            old.finishedAt = now;
        if (old.finishedAt.secsTo(now) <= finishedRetentionSecs)
            next.append(old);
    }
    std::stable_sort(next.begin(), next.end(), [&now](const AgentSession &a, const AgentSession &b) {
        const int rankA = sortRank(a, now);
        const int rankB = sortRank(b, now);
        if (rankA != rankB)
            return rankA < rankB;
        const bool busyA = a.status == "busy";
        const bool busyB = b.status == "busy";
        if (busyA != busyB)
            return busyA;
        const qint64 atA = a.lastActivity.isValid() ? a.lastActivity.toMSecsSinceEpoch() : 0;
        const qint64 atB = b.lastActivity.isValid() ? b.lastActivity.toMSecsSinceEpoch() : 0;
        return atA != atB ? atA > atB : a.pid < b.pid;
    });
    return next;
}
