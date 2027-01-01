#pragma once

#include "nudgeevent.h"

#include <QAbstractListModel>

// A past nudge. Only what describes it: nothing here could answer a prompt.
struct EventRecord
{
    QDateTime at;
    QString agent;
    QString kind;
    QString title;
    QString message;
    QString project;
    QString session;
    bool question = false;
    // Only on a feed's events, which come back to the queue after a restart.
    QString uid;
    QString source;
    QString tag;
    QString severity;
    QString url;
    QString repo;
    int pull = 0;
    QString key;
    bool read = false;
    bool removed = false;

    static EventRecord from(const NudgeEvent &event);
    static std::optional<EventRecord> parse(const QByteArray &line);
    QByteArray toLine() const;
    bool matches(const QString &query) const;
    NudgeEvent toEvent() const;
};

// ~/.stack-nudge/events.jsonl, in the macOS app's format, and the History pane
// that lists it, newest first.
class EventLog : public QAbstractListModel
{
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY changed)
    Q_PROPERTY(int total READ total NOTIFY changed)
    Q_PROPERTY(int selectedIndex READ selectedIndex NOTIFY changed)

public:
    enum Role { KindRole = Qt::UserRole + 1, TitleRole, MessageRole, ProjectRole, AgeRole, QuestionRole,
                SourceRole, TagRole, SeverityRole };

    static constexpr int maxAgeDays = 30;
    static constexpr int maxRecords = 10'000;

    // Loads the file, dropping what's past its age. An empty path keeps the
    // log in memory.
    explicit EventLog(const QString &path = {}, QObject *parent = nullptr);

    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;

    int count() const { return int(m_shown.size()); }
    int total() const { return int(m_records.size()); }
    int selectedIndex() const { return m_selected; }
    void setSelectedIndex(int index);
    void moveSelection(int delta) { setSelectedIndex(m_selected + delta); }
    const EventRecord *selected() const;

    void append(const EventRecord &record);
    // Notes that a feed's event was read, or has left the queue.
    void markRead(const QUuid &id, bool read);
    void markRemoved(const QUuid &id);
    const QList<EventRecord> &records() const { return m_records; }
    void clear();
    void setQuery(const QString &query);

signals:
    void changed();

private:
    void write(const QByteArray &line);
    void mark(const QUuid &id, const QString &what, bool value);
    void filter();

    QString m_path;
    QString m_query;
    QList<EventRecord> m_records;   // newest first
    QList<int> m_shown;
    int m_selected = 0;
};
