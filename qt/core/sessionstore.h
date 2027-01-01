#pragma once

#include "agentsession.h"

#include <QAbstractListModel>
#include <QHash>

#include <functional>
#include <optional>

// Names and mutes you gave sessions, in ~/.stack-nudge/sessions.json. Kept by
// folder and session id, so they outlive the process.
class SessionPrefs
{
public:
    explicit SessionPrefs(const QString &path = {});

    // The session's own, else one for its agent in that folder.
    QString name(const QString &agent, const QString &path, const QString &sessionId) const;
    bool isMuted(const QString &agent, const QString &path, const QString &sessionId) const;

    void setName(const AgentSession &session, const QString &name);
    void setMuted(const AgentSession &session, bool muted);

private:
    struct Entry
    {
        QString name;
        std::optional<bool> muted;
        double lastSeen = 0;
    };

    static QString key(const QString &agent, const QString &path, const QString &sessionId);
    void change(const AgentSession &session, const std::function<void(Entry &)> &edit);
    void save() const;

    QString m_path;
    QHash<QString, Entry> m_entries;
};

// The Sessions page's list.
class SessionStore : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int selectedIndex READ selectedIndex NOTIFY selectionChanged)
    Q_PROPERTY(int count READ count NOTIFY sessionsChanged)
    Q_PROPERTY(int liveCount READ liveCount NOTIFY sessionsChanged)
    Q_PROPERTY(bool scanned READ isScanned NOTIFY sessionsChanged)

public:
    enum Role { NameRole = Qt::UserRole + 1, AgentRole, PlaceRole, PathRole, StateRole, StatusRole,
                ContextRole, MutedRole, FadedRole };

    explicit SessionStore(const QString &prefsPath = {}, QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return int(m_sessions.size()); }
    int liveCount() const;
    bool isScanned() const { return m_scanned; }
    const QList<AgentSession> &sessions() const { return m_sessions; }
    void setStalledAfter(int minutes);

    void update(const QList<AgentSession> &found, const QDateTime &now = QDateTime::currentDateTime());
    void markFinished(const AgentSession &session);

    int selectedIndex() const;
    void setSelectedIndex(int index);
    void moveSelection(int delta) { setSelectedIndex(selectedIndex() + delta); }
    const AgentSession *selected() const;
    // The running session an event came from, if it can be told.
    const AgentSession *sessionFor(const NudgeEvent &event) const;

    QString displayName(const AgentSession &session) const;
    // A name somebody chose for the event's session, else its folder.
    QString nameFor(const NudgeEvent &event) const;
    bool isMuted(const NudgeEvent &event) const;
    bool isMuted(const AgentSession &session) const;
    void rename(const AgentSession &session, const QString &name);
    void toggleMuted(const AgentSession &session);

signals:
    void selectionChanged();
    void sessionsChanged();
    void namesChanged();

private:
    void refresh();

    SessionPrefs m_prefs;
    QList<AgentSession> m_sessions;
    qint64 m_selectedPid = 0;
    QString m_selectedDistro;
    bool m_scanned = false;
    int m_stalledMinutes = 0;
};
