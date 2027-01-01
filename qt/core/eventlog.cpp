#include "eventlog.h"

#include "eventstore.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

#include <algorithm>

EventRecord EventRecord::from(const NudgeEvent &event)
{
    return {event.timestamp, event.agent,
            event.kind == NudgeEvent::Kind::Permission ? "permission"
                : event.kind == NudgeEvent::Kind::Stop ? "stop" : "other",
            event.title, event.message, event.projectPath, event.sessionId, event.asksQuestion};
}

std::optional<EventRecord> EventRecord::parse(const QByteArray &line)
{
    const QJsonObject json = QJsonDocument::fromJson(line).object();
    const double at = json["at"].toDouble();
    // "state" lines are the macOS app's notes on feed events, which aren't here.
    if (at <= 0 || !json["message"].isString() || json["kind"].toString() == "state")
        return std::nullopt;
    return EventRecord{QDateTime::fromMSecsSinceEpoch(qint64(at * 1000)), json["agent"].toString(),
                       json["kind"].toString(), json["title"].toString(), json["message"].toString(),
                       json["project"].toString(), json["session"].toString(), json["question"].toBool()};
}

QByteArray EventRecord::toLine() const
{
    QJsonObject json{{"at", at.toMSecsSinceEpoch() / 1000.0}, {"agent", agent}, {"kind", kind},
                     {"title", title}, {"message", message}};
    if (!project.isEmpty())
        json.insert("project", project);
    if (!session.isEmpty())
        json.insert("session", session);
    if (question)
        json.insert("question", true);
    return QJsonDocument(json).toJson(QJsonDocument::Compact) + '\n';
}

bool EventRecord::matches(const QString &query) const
{
    for (const QString &field : {message, title, agent, NudgeEvent::projectName(project),
                                 question ? QStringLiteral("question") : QString()}) {
        if (field.contains(query, Qt::CaseInsensitive))
            return true;
    }
    return false;
}

NudgeEvent EventRecord::toEvent() const
{
    NudgeEvent event;
    event.agent = agent;
    event.projectPath = project;
    event.sessionId = session;
    return event;
}

EventLog::EventLog(const QString &path, QObject *parent) : QAbstractListModel(parent), m_path(path)
{
    QFile file(path);
    if (path.isEmpty() || !file.open(QIODevice::ReadOnly))
        return;
    const QList<QByteArray> lines = file.readAll().split('\n');
    file.close();
    const QDateTime oldest = QDateTime::currentDateTime().addDays(-maxAgeDays);
    bool dropped = false;
    for (const QByteArray &line : lines) {
        const auto record = EventRecord::parse(line);
        if (record && record->at >= oldest)
            m_records.prepend(*record);
        else if (record)
            dropped = true;
    }
    if (m_records.size() > maxRecords) {
        m_records.resize(maxRecords);
        dropped = true;
    }
    if (dropped) {
        QSaveFile trimmed(path);
        if (trimmed.open(QIODevice::WriteOnly)) {
            for (auto it = m_records.crbegin(); it != m_records.crend(); ++it)
                trimmed.write(it->toLine());
            trimmed.commit();
        }
    }
    filter();
}

int EventLog::rowCount(const QModelIndex &parent) const
{
    return parent.isValid() ? 0 : count();
}

QVariant EventLog::data(const QModelIndex &index, int role) const
{
    if (index.row() < 0 || index.row() >= count())
        return {};
    const EventRecord &record = m_records[m_shown[index.row()]];
    switch (role) {
    case KindRole:     return record.kind;
    case TitleRole:    return record.title;
    case MessageRole:  return record.message;
    case ProjectRole:  return NudgeEvent::projectName(record.project);
    case AgeRole:      return EventStore::ageLabel(record.at, QDateTime::currentDateTime());
    case QuestionRole: return record.question;
    }
    return {};
}

QHash<int, QByteArray> EventLog::roleNames() const
{
    return {{KindRole, "kind"}, {TitleRole, "title"}, {MessageRole, "message"},
            {ProjectRole, "project"}, {AgeRole, "age"}, {QuestionRole, "question"}};
}

void EventLog::setSelectedIndex(int index)
{
    m_selected = std::clamp(index, 0, std::max(0, count() - 1));
    emit changed();
}

const EventRecord *EventLog::selected() const
{
    return m_selected < count() ? &m_records[m_shown[m_selected]] : nullptr;
}

void EventLog::append(const EventRecord &record)
{
    m_records.prepend(record);
    if (!m_path.isEmpty()) {
        QDir().mkpath(QFileInfo(m_path).path());
        QFile file(m_path);
        if (file.open(QIODevice::Append))
            file.write(record.toLine());
    }
    filter();
}

void EventLog::clear()
{
    m_records.clear();
    if (!m_path.isEmpty())
        QFile::remove(m_path);
    filter();
}

void EventLog::setQuery(const QString &query)
{
    if (query.trimmed() == m_query)
        return;
    m_query = query.trimmed();
    m_selected = 0;
    filter();
}

void EventLog::filter()
{
    beginResetModel();
    m_shown.clear();
    for (int i = 0; i < m_records.size(); ++i) {
        if (m_query.isEmpty() || m_records[i].matches(m_query))
            m_shown.append(i);
    }
    endResetModel();
    setSelectedIndex(m_selected);
}
