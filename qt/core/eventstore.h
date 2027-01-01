#pragma once

#include "nudgeevent.h"

#include <QAbstractListModel>
#include <QList>

#include <functional>

// The live queue behind the Events page, newest first. Follows
// panel/EventStore.swift for capping, de-duplication and selection.
class EventStore : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int selectedIndex READ selectedIndex WRITE setSelectedIndex NOTIFY selectionChanged)
    Q_PROPERTY(int count READ count NOTIFY eventsChanged)
    Q_PROPERTY(int pendingCount READ pendingCount NOTIFY eventsChanged)

public:
    enum Role { KindRole = Qt::UserRole + 1, TitleRole, MessageRole, ProjectRole, AgeRole,
                BlockingRole, QuestionRole, UnreadRole, SnoozedRole };

    static constexpr int maxTotal = 100;

    using QAbstractListModel::QAbstractListModel;

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return int(m_events.size()); }
    int pendingCount() const;
    int selectedIndex() const;
    void setSelectedIndex(int index);
    void moveSelection(int delta);

    const NudgeEvent *selected() const;
    const NudgeEvent *find(const QUuid &id) const;

    // False when it repeats an event that just landed.
    bool append(const NudgeEvent &event);
    void remove(const QUuid &id);
    void setBlocking(const QUuid &id, bool blocking);
    void setSnoozedUntil(const QUuid &id, const QDateTime &until);
    void toggleRead(const QUuid &id);
    void markAllRead();
    void refreshAges();
    const QList<NudgeEvent> &events() const { return m_events; }

    void setMaxPerSession(int count);
    // What to call an event's session in its row, instead of its folder.
    void setNamer(std::function<QString(const NudgeEvent &)> namer) { m_namer = std::move(namer); }

    static QString ageLabel(const QDateTime &then, const QDateTime &now);

signals:
    void selectionChanged();
    void eventsChanged();
    // An event left the list without being answered (pruned by a cap).
    void dropped(const QUuid &id);

private:
    int indexOf(const QUuid &id) const;
    void removeAt(int row);
    void prune();
    void rowChanged(int row);

    QList<NudgeEvent> m_events;
    QUuid m_selected;
    int m_maxPerSession = 5;
    std::function<QString(const NudgeEvent &)> m_namer;
};
