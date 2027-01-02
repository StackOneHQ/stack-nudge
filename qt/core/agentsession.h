#pragma once

#include "nudgeevent.h"

#include <QDateTime>
#include <QHash>
#include <QList>
#include <QString>

#include <optional>

// One agent running in a terminal, in a WSL distro or on this computer itself.
struct AgentSession
{
    qint64 pid = 0;
    QString distro = {};         // empty on this computer itself
    QString agent = {};          // claude, codex, gemini, agy or pi
    QString path = {};
    QString home = {};           // to shorten `path` with
    // How to find its tab: the processes in Windows, the tty anywhere else.
    QString tty = {};
    QString tmux = {};           // the socket of the tmux it's in
    quint32 terminalPid = 0;
    quint32 tabPid = 0;

    // From Claude Code's ~/.claude/sessions/<pid>.json.
    QString sessionId = {};
    QString agentName = {};      // only a name somebody chose
    QString status = {};         // "busy", "idle", or empty when the agent doesn't say
    QDateTime lastActivity = {};

    qint64 contextTokens = 0;
    QString model = {};

    QDateTime finishedAt = {};   // valid once the process is gone

    bool isFinished() const { return finishedAt.isValid(); }
    bool isDormant(const QDateTime &now) const;
    // Says it's busy, but nothing has come of it for a while. 0 minutes is never.
    bool isStalled(const QDateTime &now, int minutes) const;
    bool isSameProcess(const AgentSession &other) const { return pid == other.pid && distro == other.distro; }
    bool owns(const NudgeEvent &event) const;

    QString projectName() const;
    QString displayPath() const;
    QString contextLabel() const;
    QString statusLabel(const QDateTime &now) const;
};

namespace AgentSessions {

// "claude-code" on the wire is "claude" in the process list.
QString canonicalAgent(const QString &agent);

// The agent a command line runs, or empty. Helpers an agent starts for itself
// (daemons, app servers) aren't sessions.
QString detectAgent(const QStringList &arguments);

// Fills in what a Claude Code session file says. False for a headless run.
bool applySidecar(AgentSession &session, const QByteArray &json);

// Context size and model at the last turn, from the end of a transcript.
void applyTranscript(AgentSession &session, const QByteArray &tail);

// The same from the end of a Codex rollout.
void applyRollout(AgentSession &session, const QByteArray &tail);

// A shell script listing a distro's agents, and the parser for what it prints.
QByteArray scanScript();
QList<AgentSession> parseScan(const QByteArray &output, const QString &distro);

// The list to show next: what's running, then what stopped in the last 30s.
QList<AgentSession> reconcile(const QList<AgentSession> &previous, const QList<AgentSession> &found,
                              const QDateTime &now);

}

// Says when a session's context first passes a size, and again only after it
// has been compacted or cleared.
class ContextAlerts
{
public:
    bool crossed(const QString &sessionId, qint64 tokens, qint64 threshold);

private:
    struct Seen { qint64 tokens = 0; bool told = false; };
    QHash<QString, Seen> m_seen;
};
