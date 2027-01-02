#pragma once

#include "eventfilter.h"
#include "eventlog.h"
#include "nudgeevent.h"

#include <QAbstractListModel>
#include <QList>
#include <QSet>

#include <functional>

// The live queue behind the Events page, newest first. Follows
// panel/EventStore.swift for capping, de-duplication and selection.
class EventStore : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int selectedIndex READ selectedIndex WRITE setSelectedIndex NOTIFY selectionChanged)
    Q_PROPERTY(int count READ count NOTIFY eventsChanged)
    // How many rows the filter leaves.
    Q_PROPERTY(int shownCount READ shownCount NOTIFY eventsChanged)
    Q_PROPERTY(int pendingCount READ pendingCount NOTIFY eventsChanged)

public:
    enum Role { KindRole = Qt::UserRole + 1, TitleRole, MessageRole, ProjectRole, AgeRole,
                BlockingRole, QuestionRole, UnreadRole, SnoozedRole,
                SourceRole, TagRole, SeverityRole, MembersRole, ExpandedRole, ShownRole };

    static constexpr int maxTotal = 100;
    // Each feed has its own allowance, so a busy week of pull requests can't
    // push an agent's prompts out.
    static constexpr int maxPerFeed = 20;
    static constexpr int restoreDays = 7;

    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return int(m_events.size()); }
    int shownCount() const;
    int pendingCount() const;
    int selectedIndex() const;
    void setSelectedIndex(int index);
    void moveSelection(int delta);

    const NudgeEvent *selected() const;
    const NudgeEvent *find(const QUuid &id) const;

    // False when it repeats an event that just landed.
    bool append(const NudgeEvent &event);
    // Brings a feed's events back after a restart, from the history, which is
    // newest first.
    void restoreFeed(const QList<EventRecord> &records, const QDateTime &now);
    void remove(const QUuid &id);
    int feedCount() const;
    void clearFeed();
    void setExpanded(const QUuid &id, bool expanded);
    bool isExpanded(const QUuid &id) const { return m_expanded.contains(id); }
    void setBlocking(const QUuid &id, bool blocking);
    void setSnoozedUntil(const QUuid &id, const QDateTime &until);
    void toggleRead(const QUuid &id);
    void setRead(const QUuid &id, bool read);
    void markAllRead();
    void refreshAges();
    const QList<NudgeEvent> &events() const { return m_events; }

    const EventFilter &filter() const { return m_filter; }
    void setFilter(const EventFilter &filter);

    void setMaxPerSession(int count);
    // What to call an event's session in its row, instead of its folder.
    void setNamer(std::function<QString(const NudgeEvent &)> namer) { m_namer = std::move(namer); }

    static QString ageLabel(const QDateTime &then, const QDateTime &now);

signals:
    void selectionChanged();
    void eventsChanged();
    // An event left the list without being answered (pruned by a cap).
    void dropped(const QUuid &id);
    // For the history to remember.
    void feedRead(const QUuid &id, bool read);
    void feedRemoved(const QUuid &id);

private:
    int indexOf(const QUuid &id) const;
    void removeAt(int row);
    // The first row showing, or none: a hidden one is never selected, since
    // keys act on the selection.
    void selectFirst();
    void prune();
    void rowChanged(int row);
    std::optional<NudgeEvent> takeEarlier(const NudgeEvent &event);

    QList<NudgeEvent> m_events;
    QUuid m_selected;
    QSet<QUuid> m_expanded;
    EventFilter m_filter;
    int m_maxPerSession = 5;
    std::function<QString(const NudgeEvent &)> m_namer;
};
