#include "eventstore.h"

#include <QHash>

#include <algorithm>

namespace {

NudgeEvent merged(const NudgeEvent &earlier, const NudgeEvent &event)
{
    const auto members = [](const NudgeEvent &one) {
        return one.members.isEmpty() ? QList<FeedMember>{{one.title, one.message, one.url, one.timestamp}} : one.members;
    };
    NudgeEvent both = event;
    both.members = (members(event) + members(earlier)).mid(0, NudgeEvent::maxMembers);
    both.severity = std::max(earlier.severity, event.severity);
    both.title = QStringLiteral("%1 new comments on %2#%3").arg(both.members.size())
                     .arg(NudgeEvent::projectName(event.repo)).arg(event.pull);
    if (both.url.isEmpty())
        both.url = earlier.url;
    return both;
}

}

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
    case SourceRole:   return event.source;
    case TagRole:      return event.tag;
    case SeverityRole: return NudgeEvent::severityName(event.severity);
    case ExpandedRole: return isExpanded(event.id);
    case ShownRole:    return m_filter.shows(event);
    case MembersRole: {
        QVariantList members;
        for (const FeedMember &member : event.members)
            members.append(QVariantMap{{"title", member.title}, {"message", member.message}, {"url", member.url}});
        return members;
    }
    }
    return {};
}

QHash<int, QByteArray> EventStore::roleNames() const
{
    return {{KindRole, "kind"}, {TitleRole, "title"}, {MessageRole, "message"}, {ProjectRole, "project"},
            {AgeRole, "age"}, {BlockingRole, "blocking"}, {QuestionRole, "question"},
            {UnreadRole, "unread"}, {SnoozedRole, "snoozed"}, {SourceRole, "source"}, {TagRole, "tag"},
            {SeverityRole, "severity"}, {MembersRole, "members"}, {ExpandedRole, "expanded"},
            {ShownRole, "shown"}};
}

int EventStore::shownCount() const
{
    return int(std::count_if(m_events.cbegin(), m_events.cend(),
                             [this](const NudgeEvent &event) { return m_filter.shows(event); }));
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
    QList<int> shown;
    for (int i = 0; i < count(); ++i) {
        if (m_filter.shows(m_events[i]))
            shown.append(i);
    }
    if (shown.isEmpty())
        return;
    const int at = std::max(0, int(shown.indexOf(selectedIndex())));
    setSelectedIndex(shown[std::clamp(at + delta, 0, int(shown.size()) - 1)]);
}

void EventStore::selectFirst()
{
    const auto first = std::find_if(m_events.cbegin(), m_events.cend(),
                                    [this](const NudgeEvent &event) { return m_filter.shows(event); });
    m_selected = first == m_events.cend() ? QUuid() : first->id;
}

void EventStore::setFilter(const EventFilter &filter)
{
    m_filter = filter;
    if (!selected() || !m_filter.shows(*selected()))
        selectFirst();
    if (!m_events.isEmpty())
        emit dataChanged(index(0), index(count() - 1), {ShownRole});
    emit selectionChanged();
    emit eventsChanged();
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
                   && existing.sessionId == event.sessionId
                   && existing.source == event.source && existing.key == event.key;
           });
    if (duplicate)
        return false;

    NudgeEvent added = event;
    // A feed's news arrives in the background: taking the selection would put
    // it under a key meant for the prompt you were reading.
    bool select = !event.isFeed() || !selected();
    if (const auto earlier = takeEarlier(event)) {
        select = select || earlier->id == m_selected;
        if (event.key.isEmpty())
            added = merged(*earlier, event);
        if (m_expanded.remove(earlier->id) && event.key.isEmpty())
            m_expanded.insert(added.id);
    }
    beginInsertRows({}, 0, 0);
    m_events.prepend(added);
    endInsertRows();
    prune();
    if (select && m_filter.shows(added))
        m_selected = event.id;
    else if (!selected())
        selectFirst();
    emit selectionChanged();
    emit eventsChanged();
    return true;
}

// What a feed's event takes the place of: its earlier self by key, or earlier
// review comments on the same pull request, which share a row. A key means
// "this replaces that", so a keyed event is never one of the comments.
std::optional<NudgeEvent> EventStore::takeEarlier(const NudgeEvent &event)
{
    if (!event.isFeed())
        return std::nullopt;
    const bool comment = event.key.isEmpty() && event.tag == "review" && !event.repo.isEmpty() && event.pull;
    for (int i = 0; i < count(); ++i) {
        const NudgeEvent &existing = m_events[i];
        if (existing.source != event.source || existing.key != event.key)
            continue;
        if (event.key.isEmpty() && !(comment && existing.tag == event.tag && existing.repo == event.repo && existing.pull == event.pull))
            continue;
        const NudgeEvent earlier = existing;
        removeAt(i);
        emit feedRemoved(earlier.id);
        return earlier;
    }
    return std::nullopt;
}

void EventStore::prune()
{
    QHash<QString, int> seen;
    QList<QUuid> excess;
    int left = count();
    for (const NudgeEvent &event : std::as_const(m_events)) {
        const QString key = event.isFeed() ? "feed:" + event.source
            : event.sessionId.isEmpty() ? event.agent + QLatin1Char(':') + event.projectPath : event.sessionId;
        if (++seen[key] > (event.isFeed() ? maxPerFeed : m_maxPerSession)) {
            excess.append(event.id);
            --left;
        }
    }
    // Past the ceiling the oldest go, a feed's before any agent's.
    for (const bool feed : {true, false}) {
        for (auto it = m_events.crbegin(); it != m_events.crend() && left > maxTotal; ++it) {
            if (it->isFeed() == feed && !excess.contains(it->id)) {
                excess.append(it->id);
                --left;
            }
        }
    }
    for (const QUuid &id : excess) {
        removeAt(indexOf(id));
        emit dropped(id);
    }
}

void EventStore::restoreFeed(const QList<EventRecord> &records, const QDateTime &now)
{
    QList<NudgeEvent> restored;
    QSet<QString> keys;
    for (const EventRecord &record : records) {
        if (record.source.isEmpty() || record.removed || record.at.daysTo(now) > restoreDays)
            continue;
        const NudgeEvent event = record.toEvent();
        // The newest under a key is the one that replaced the rest.
        const bool repeated = !event.key.isEmpty() && keys.contains(event.source + u'|' + event.key);
        if (event.id.isNull() || repeated || find(event.id))
            continue;
        keys.insert(event.source + u'|' + event.key);
        restored.append(event);
    }
    if (restored.isEmpty())
        return;
    beginResetModel();
    m_events += restored;
    std::stable_sort(m_events.begin(), m_events.end(),
                     [](const NudgeEvent &a, const NudgeEvent &b) { return a.timestamp > b.timestamp; });
    endResetModel();
    prune();
    if (!selected())
        selectFirst();
    emit selectionChanged();
    emit eventsChanged();
}

int EventStore::feedCount() const
{
    return int(std::count_if(m_events.cbegin(), m_events.cend(), [](const NudgeEvent &event) { return event.isFeed(); }));
}

void EventStore::clearFeed()
{
    const QList<NudgeEvent> all = m_events;
    for (const NudgeEvent &event : all) {
        if (event.isFeed())
            remove(event.id);
    }
}

void EventStore::setExpanded(const QUuid &id, bool expanded)
{
    const int row = indexOf(id);
    if (row < 0 || m_events[row].members.isEmpty() || isExpanded(id) == expanded)
        return;
    if (expanded)
        m_expanded.insert(id);
    else
        m_expanded.remove(id);
    rowChanged(row);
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
    const bool feed = m_events[row].isFeed();
    removeAt(row);
    m_expanded.remove(id);
    if (feed)
        emit feedRemoved(id);
    if (wasSelected)
        selectFirst();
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

void EventStore::setRead(const QUuid &id, bool read)
{
    const int row = indexOf(id);
    if (row < 0 || !m_events[row].isReadable() || m_events[row].isRead == read)
        return;
    m_events[row].isRead = read;
    if (m_events[row].isFeed())
        emit feedRead(id, read);
    rowChanged(row);
}

void EventStore::toggleRead(const QUuid &id)
{
    if (const NudgeEvent *event = find(id))
        setRead(id, !event->isRead);
}

void EventStore::markAllRead()
{
    for (int i = 0; i < count(); ++i)
        setRead(m_events[i].id, true);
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
