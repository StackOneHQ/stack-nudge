#pragma once

#include <QByteArray>
#include <QJsonObject>
#include <QString>

// What the hook decides from the JSON an agent hands it on stdin. Port of the
// payload rules in notify.sh; the reasoning behind each is documented there.
class HookPayload
{
public:
    HookPayload(const QString &agent, const QString &event, const QByteArray &json);

    // A top-level string field; empty when absent or not a string.
    QString field(const QString &name) const;

    // Whether the panel may answer this event. False whenever we can't tell
    // what it is: a question must never be answered with a blind "allow".
    bool isBlockable() const;

    QString title() const;
    QString message() const;

    // Which subagent is asking; empty for the session itself.
    QString subagentLabel() const;

    // True for a Stop that only handed control to a background subagent.
    // `transcript` is the contents of the file `transcript_path` names.
    bool backgroundSubagentPending(const QByteArray &transcript) const;

    // The line sent to the app, without its trailing newline.
    QJsonObject toWire(const QString &fallbackProject) const;

    static QString agentLabel(const QString &agent);

    // A run with nobody at a terminal (`claude -p`, the SDKs).
    static bool isHeadless(const QString &agent, const QString &entrypoint);

    // A path inside WSL as Windows reaches it. Windows paths, and any path
    // when `distro` is empty, come back unchanged.
    static QString windowsPath(const QString &path, const QString &distro);

private:
    QString permissionContext() const;

    QString m_agent;
    QString m_event;
    QJsonObject m_json;
};
