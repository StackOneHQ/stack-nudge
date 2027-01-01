#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QString>
#include <QUuid>

#include <optional>

struct NudgeEvent
{
    enum class Kind { Stop, Permission, Other };

    QUuid id = QUuid::createUuid();
    QString agent;
    Kind kind = Kind::Other;
    QString title;
    QString message;
    QString projectPath;
    QString sessionId;
    QString distro;         // empty in Windows itself
    QDateTime timestamp;
    // The terminal hosting the agent, and the process that owns its tab.
    quint32 terminalPid = 0;
    quint32 tabPid = 0;
    // A hook is waiting on its connection for the answer. Cleared when the
    // connection drops, since nothing is left to read a decision.
    bool isBlocking = false;
    bool asksQuestion = false;
    bool isRead = false;
    QDateTime snoozedUntil;

    // Agent notices that wait on no answer. A prompt or a question is pending
    // until it's dealt with, never "read".
    bool isReadable() const { return kind != Kind::Permission && !asksQuestion; }
    bool isPending() const;
    QString projectName() const { return projectName(projectPath); }
    static QString projectName(const QString &path);

    // One wire line; nullopt when it's malformed or lacks a required field.
    static std::optional<NudgeEvent> parse(const QByteArray &line);
};
