#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QList>
#include <QString>
#include <QUuid>

#include <optional>

// One comment behind a row that stands for several.
struct FeedMember
{
    QString title;
    QString message;
    QString url;
    QDateTime at;
};

struct NudgeEvent
{
    enum class Kind { Stop, Permission, Other };
    enum class Severity { Info, Action, Alert };

    static constexpr int maxMembers = 50;

    QUuid id = QUuid::createUuid();
    QString agent;
    Kind kind = Kind::Other;
    QString title;
    QString message;
    QString projectPath;
    QString sessionId;
    QString distro;         // empty on this computer itself
    QDateTime timestamp;
    // The terminal hosting the agent, and the process that owns its tab.
    quint32 terminalPid = 0;
    quint32 tabPid = 0;
    QString tty;            // the tab's, except in Windows
    QString tmux;           // the socket of the tmux it's in
    // A hook is waiting on its connection for the answer. Cleared when the
    // connection drops, since nothing is left to read a decision.
    bool isBlocking = false;
    bool asksQuestion = false;
    bool isRead = false;
    QDateTime snoozedUntil;

    // News from somewhere other than an agent: "github", "calendar" or
    // "script". Empty for an agent's own events.
    QString source;
    QString tag;
    Severity severity = Severity::Info;
    QString url;
    QString repo;           // "owner/name"
    int pull = 0;
    // A newer event with the same key takes this one's place.
    QString key;
    QList<FeedMember> members;  // newest first

    bool isFeed() const { return !source.isEmpty(); }
    QString sourceLabel() const;
    // "GitHub · api#9", in place of a session's name.
    QString chip() const;

    // Notices that wait on no answer. A prompt or a question is pending
    // until it's dealt with, never "read".
    bool isReadable() const { return kind != Kind::Permission && !asksQuestion; }
    bool isPending() const;
    QString projectName() const { return projectName(projectPath); }
    static QString projectName(const QString &path);

    // The link if a browser may be handed it, otherwise nothing.
    static QString webUrl(const QString &url);
    static QString severityName(Severity severity);
    static Severity severityFrom(const QString &name);

    // One wire line; nullopt when it's malformed or lacks a required field.
    static std::optional<NudgeEvent> parse(const QByteArray &line);
};
