#include "eventstore.h"

#include <QHash>

#include <algorithm>

int EventStore::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : count();
}

QVariant EventStore::data(const QModelIndex &index, int role) const
{
    if (index.row() < 0 || index.row() >= count())
        return {};
    const NudgeEvent &event = m_events[index.row()];
    switch (role) {
    case KindRole:
        return event.kind == NudgeEvent::Kind::Permission ? QStringLiteral("permission")
            : event.kind == NudgeEvent::Kind::Stop ? QStringLiteral("stop") : QStringLiteral("other");
    case TitleRole:    return event.title;
    case MessageRole:  return event.message;
    case ProjectRole:  return m_namer ? m_namer(event) : event.projectName();
    case AgeRole:      return ageLabel(event.timestamp, QDateTime::currentDateTime());
    case BlockingRole: return event.isBlocking;
    case QuestionRole: return event.asksQuestion;
    case UnreadRole:   return event.isPending();
    case SnoozedRole:  return event.snoozedUntil > QDateTime::currentDateTime();
    }
    return {};
}

QHash<int, QByteArray> EventStore::roleNames() const
{
    return {{KindRole, "kind"}, {TitleRole, "title"}, {MessageRole, "message"}, {ProjectRole, "project"},
            {AgeRole, "age"}, {BlockingRole, "blocking"}, {QuestionRole, "question"},
            {UnreadRole, "unread"}, {SnoozedRole, "snoozed"}};
}

int EventStore::pendingCount() const
{
    return int(std::count_if(m_events.cbegin(), m_events.cend(),
                             [](const NudgeEvent &event) { return event.isPending(); }));
}

int EventStore::indexOf(const QUuid &id) const
{
    for (int i = 0; i < count(); ++i) {
        if (m_events[i].id == id)
            return i;
    }
    return -1;
}

int EventStore::selectedIndex() const
{
    return indexOf(m_selected);
}

void EventStore::setSelectedIndex(int index)
{
    if (m_events.isEmpty())
        return;
    const QUuid id = m_events[std::clamp(index, 0, count() - 1)].id;
    if (id == m_selected)
        return;
    m_selected = id;
    emit selectionChanged();
}

void EventStore::moveSelection(int delta)
{
    setSelectedIndex(selectedIndex() + delta);
}

const NudgeEvent *EventStore::selected() const
{
    return find(m_selected);
}

const NudgeEvent *EventStore::find(const QUuid &id) const
{
    const int row = indexOf(id);
    return row < 0 ? nullptr : &m_events[row];
}

bool EventStore::append(const NudgeEvent &event)
{
    // Claude Code occasionally fires the same Stop twice in rapid succession.
    // Two blocking prompts are never duplicates: each has its own hook waiting.
    const bool duplicate = !event.isBlocking
        && std::any_of(m_events.cbegin(), m_events.cend(), [&event](const NudgeEvent &existing) {
               return std::abs(event.timestamp.msecsTo(existing.timestamp)) < 2000
                   && existing.agent == event.agent && existing.kind == event.kind
                   && existing.title == event.title && existing.message == event.message
                   && existing.sessionId == event.sessionId;
           });
    if (duplicate)
        return false;

    beginInsertRows({}, 0, 0);
    m_events.prepend(event);
    endInsertRows();
    prune();
    m_selected = event.id;
    emit selectionChanged();
    emit eventsChanged();
    return true;
}

void EventStore::prune()
{
    QHash<QString, int> seen;
    QList<QUuid> excess;
    for (int i = 0; i < count(); ++i) {
        const NudgeEvent &event = m_events[i];
        const QString key = event.sessionId.isEmpty()
            ? event.agent + QLatin1Char(':') + event.projectPath : event.sessionId;
        if (++seen[key] > m_maxPerSession || i >= maxTotal)
            excess.append(event.id);
    }
    for (const QUuid &id : excess) {
        removeAt(indexOf(id));
        emit dropped(id);
    }
}

void EventStore::removeAt(int row)
{
    beginRemoveRows({}, row, row);
    m_events.removeAt(row);
    endRemoveRows();
}

void EventStore::remove(const QUuid &id)
{
    const int row = indexOf(id);
    if (row < 0)
        return;
    const bool wasSelected = id == m_selected;
    removeAt(row);
    if (wasSelected) {
        m_selected = m_events.isEmpty() ? QUuid() : m_events.first().id;
    }
    // The selected row's index can move even when the selection doesn't.
    emit selectionChanged();
    emit eventsChanged();
}

void EventStore::rowChanged(int row)
{
    emit dataChanged(index(row), index(row));
    emit selectionChanged();
    emit eventsChanged();
}

void EventStore::setBlocking(const QUuid &id, bool blocking)
{
    const int row = indexOf(id);
    if (row < 0 || m_events[row].isBlocking == blocking)
        return;
    m_events[row].isBlocking = blocking;
    // Answered in the agent's own prompt, or timed out: nothing waits on you.
    if (!blocking)
        m_events[row].isRead = true;
    rowChanged(row);
}

void EventStore::setSnoozedUntil(const QUuid &id, const QDateTime &until)
{
    const int row = indexOf(id);
    if (row < 0)
        return;
    m_events[row].snoozedUntil = until;
    rowChanged(row);
}

void EventStore::toggleRead(const QUuid &id)
{
    const int row = indexOf(id);
    if (row < 0 || !m_events[row].isReadable())
        return;
    m_events[row].isRead = !m_events[row].isRead;
    rowChanged(row);
}

void EventStore::markAllRead()
{
    for (int i = 0; i < count(); ++i) {
        if (m_events[i].isReadable() && !m_events[i].isRead) {
            m_events[i].isRead = true;
            rowChanged(i);
        }
    }
}

void EventStore::refreshAges()
{
    if (!m_events.isEmpty())
        emit dataChanged(index(0), index(count() - 1), {AgeRole, SnoozedRole, ProjectRole});
}

void EventStore::setMaxPerSession(int count)
{
    m_maxPerSession = count;
    prune();
    emit selectionChanged();
    emit eventsChanged();
}

QString EventStore::ageLabel(const QDateTime &then, const QDateTime &now)
{
    const qint64 seconds = std::max<qint64>(0, then.secsTo(now));
    if (seconds < 60)    return QStringLiteral("%1 sec ago").arg(seconds);
    if (seconds < 3600)  return QStringLiteral("%1 min ago").arg(seconds / 60);
    if (seconds < 86400) return QStringLiteral("%1 hr ago").arg(seconds / 3600);
    return QStringLiteral("%1 d ago").arg(seconds / 86400);
}
