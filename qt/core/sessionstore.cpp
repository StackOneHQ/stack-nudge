#include "sessionstore.h"

#include "platform.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

#include <algorithm>

SessionPrefs::SessionPrefs(const QString &path) : m_path(path)
{
    QFile file(path);
    if (path.isEmpty() || !file.open(QIODevice::ReadOnly))
        return;
    const QJsonObject all = QJsonDocument::fromJson(file.readAll()).object();
    for (auto it = all.begin(); it != all.end(); ++it) {
        const QJsonObject saved = it.value().toObject();
        Entry entry{saved["customName"].toString(), std::nullopt, saved["lastSeenAt"].toDouble()};
        if (saved["muted"].isBool())
            entry.muted = saved["muted"].toBool();
        m_entries.insert(it.key(), entry);
    }
}

QString SessionPrefs::key(const QString &agent, const QString &path, const QString &sessionId)
{
    const QString folder = AgentSessions::canonicalAgent(agent) + "::" + path;
    return sessionId.isEmpty() ? folder : folder + "::" + sessionId;
}

QString SessionPrefs::name(const QString &agent, const QString &path, const QString &sessionId) const
{
    const QString own = m_entries.value(key(agent, path, sessionId)).name;
    return own.isEmpty() ? m_entries.value(key(agent, path, {})).name : own;
}

bool SessionPrefs::isMuted(const QString &agent, const QString &path, const QString &sessionId) const
{
    const std::optional<bool> own = m_entries.value(key(agent, path, sessionId)).muted;
    return own ? *own : m_entries.value(key(agent, path, {})).muted.value_or(false);
}

void SessionPrefs::setName(const AgentSession &session, const QString &name)
{
    change(session, [&name](Entry &entry) { entry.name = name.trimmed(); });
}

void SessionPrefs::setMuted(const AgentSession &session, bool muted)
{
    change(session, [muted](Entry &entry) { entry.muted = muted; });
}

void SessionPrefs::change(const AgentSession &session, const std::function<void(Entry &)> &edit)
{
    const QString id = key(session.agent, session.path, session.sessionId);
    Entry entry = m_entries.value(id);
    edit(entry);
    entry.lastSeen = double(QDateTime::currentSecsSinceEpoch());
    // An explicit "not muted" only matters over a folder that is.
    const bool folderMuted = !session.sessionId.isEmpty() && isMuted(session.agent, session.path, {});
    if (entry.name.isEmpty() && (!entry.muted || (!*entry.muted && !folderMuted)))
        m_entries.remove(id);
    else
        m_entries.insert(id, entry);
    save();
}

void SessionPrefs::save() const
{
    if (m_path.isEmpty())
        return;
    QJsonObject all;
    for (auto it = m_entries.cbegin(); it != m_entries.cend(); ++it) {
        QJsonObject entry{{"lastSeenAt", it->lastSeen}};
        if (!it->name.isEmpty())
            entry.insert("customName", it->name);
        if (it->muted)
            entry.insert("muted", *it->muted);
        all.insert(it.key(), entry);
    }
    QDir().mkpath(QFileInfo(m_path).path());
    QSaveFile file(m_path);
    if (file.open(QIODevice::WriteOnly)) {
        file.write(QJsonDocument(all).toJson());
        file.commit();
    }
}

SessionStore::SessionStore(const QString &prefsPath, QObject *parent)
    : QAbstractListModel(parent), m_prefs(prefsPath)
{
}

int SessionStore::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : count();
}

QVariant SessionStore::data(const QModelIndex &index, int role) const
{
    if (index.row() < 0 || index.row() >= count())
        return {};
    const AgentSession &session = m_sessions[index.row()];
    const QDateTime now = QDateTime::currentDateTime();
    switch (role) {
    case NameRole:    return displayName(session);
    case AgentRole:   return session.agent;
    case PlaceRole:   return session.distro.isEmpty() ? Platform::thisComputer() : session.distro;
    case PathRole:    return session.displayPath();
    case StateRole:
        return session.isFinished() || session.isDormant(now) ? QStringLiteral("off")
            : session.isStalled(now, m_stalledMinutes) ? QStringLiteral("stalled")
            : session.status == "busy" ? QStringLiteral("busy") : QStringLiteral("idle");
    case StatusRole:
        if (session.isStalled(now, m_stalledMinutes))
            return QStringLiteral("stalled \u00B7 no output for %1 min").arg(session.lastActivity.secsTo(now) / 60);
        return session.statusLabel(now);
    case ContextRole: return session.contextLabel();
    case MutedRole:   return isMuted(session);
    case FadedRole:   return session.isFinished() || session.isDormant(now);
    }
    return {};
}

QHash<int, QByteArray> SessionStore::roleNames() const
{
    return {{NameRole, "name"}, {AgentRole, "agent"}, {PlaceRole, "place"}, {PathRole, "path"},
            {StateRole, "activity"}, {StatusRole, "status"}, {ContextRole, "context"},
            {MutedRole, "muted"}, {FadedRole, "faded"}};
}

int SessionStore::liveCount() const
{
    const QDateTime now = QDateTime::currentDateTime();
    return int(std::count_if(m_sessions.cbegin(), m_sessions.cend(), [&now](const AgentSession &session) {
        return !session.isFinished() && !session.isDormant(now);
    }));
}

void SessionStore::update(const QList<AgentSession> &found, const QDateTime &now)
{
    const QList<AgentSession> next = AgentSessions::reconcile(m_sessions, found, now);
    const bool sameRows = next.size() == m_sessions.size()
        && std::equal(next.cbegin(), next.cend(), m_sessions.cbegin(),
                      [](const AgentSession &a, const AgentSession &b) { return a.isSameProcess(b); });
    // Only a changed line-up resets the view, so a poll doesn't lose its scroll
    // position or a name being typed.
    if (sameRows) {
        m_sessions = next;
    } else {
        beginResetModel();
        m_sessions = next;
        endResetModel();
    }
    m_scanned = true;
    if (selectedIndex() < 0 && !m_sessions.isEmpty()) {
        m_selectedPid = m_sessions.first().pid;
        m_selectedDistro = m_sessions.first().distro;
    }
    refresh();
}

void SessionStore::markFinished(const AgentSession &session)
{
    for (AgentSession &existing : m_sessions) {
        if (existing.isSameProcess(session))
            existing.finishedAt = QDateTime::currentDateTime();
    }
    refresh();
}

void SessionStore::setStalledAfter(int minutes)
{
    m_stalledMinutes = minutes;
    refresh();
}

void SessionStore::refresh()
{
    if (!m_sessions.isEmpty())
        emit dataChanged(index(0), index(count() - 1));
    emit sessionsChanged();
    emit selectionChanged();
}

int SessionStore::selectedIndex() const
{
    for (int i = 0; i < count(); ++i) {
        if (m_sessions[i].pid == m_selectedPid && m_sessions[i].distro == m_selectedDistro)
            return i;
    }
    return -1;
}

void SessionStore::setSelectedIndex(int index)
{
    if (m_sessions.isEmpty())
        return;
    const AgentSession &session = m_sessions[std::clamp(index, 0, count() - 1)];
    m_selectedPid = session.pid;
    m_selectedDistro = session.distro;
    emit selectionChanged();
}

const AgentSession *SessionStore::selected() const
{
    const int row = selectedIndex();
    return row < 0 ? nullptr : &m_sessions[row];
}

const AgentSession *SessionStore::sessionFor(const NudgeEvent &event) const
{
    for (const AgentSession &session : m_sessions) {
        if (!session.isFinished() && session.owns(event))
            return &session;
    }
    return nullptr;
}

QString SessionStore::displayName(const AgentSession &session) const
{
    const QString custom = m_prefs.name(session.agent, session.path, session.sessionId);
    if (!custom.isEmpty())
        return custom;
    if (!session.agentName.isEmpty())
        return session.agentName;
    const QString project = session.projectName();
    return project.isEmpty() ? QStringLiteral("(no project)") : project;
}

QString SessionStore::nameFor(const NudgeEvent &event) const
{
    const QString custom = m_prefs.name(event.agent, event.projectPath, event.sessionId);
    if (!custom.isEmpty())
        return custom;
    const AgentSession *session = sessionFor(event);
    return session ? displayName(*session) : event.projectName();
}

bool SessionStore::isMuted(const NudgeEvent &event) const
{
    // An agent can move folders mid-session; what you muted is where it started.
    if (const AgentSession *session = sessionFor(event))
        return isMuted(*session);
    return m_prefs.isMuted(event.agent, event.projectPath, event.sessionId);
}

bool SessionStore::isMuted(const AgentSession &session) const
{
    return m_prefs.isMuted(session.agent, session.path, session.sessionId);
}

void SessionStore::rename(const AgentSession &session, const QString &name)
{
    m_prefs.setName(session, name);
    refresh();
    emit namesChanged();
}

void SessionStore::toggleMuted(const AgentSession &session)
{
    m_prefs.setMuted(session, !isMuted(session));
    refresh();
}
