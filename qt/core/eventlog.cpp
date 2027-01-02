#include "eventlog.h"

#include "eventstore.h"

#include <QDir>
#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>

#include <algorithm>

namespace {

// A line of this kind changes the event it names and is never listed itself.
const QString markerKind = QStringLiteral("state");

constexpr std::pair<const char *, QString EventRecord::*> textFields[] = {
    {"agent", &EventRecord::agent}, {"kind", &EventRecord::kind}, {"title", &EventRecord::title},
    {"message", &EventRecord::message}, {"project", &EventRecord::project}, {"session", &EventRecord::session},
    {"uid", &EventRecord::uid}, {"source", &EventRecord::source}, {"tag", &EventRecord::tag},
    {"severity", &EventRecord::severity}, {"url", &EventRecord::url}, {"repo", &EventRecord::repo},
    {"key", &EventRecord::key}};
constexpr std::pair<const char *, bool EventRecord::*> flagFields[] = {
    {"question", &EventRecord::question}, {"read", &EventRecord::read}, {"removed", &EventRecord::removed}};

// As Swift spells a UUID.
QString uidFor(const QUuid &id)
{
    return id.toString(QUuid::WithoutBraces).toUpper();
}

}

EventRecord EventRecord::from(const NudgeEvent &event)
{
    EventRecord record;
    record.at = event.timestamp;
    record.agent = event.agent;
    record.kind = event.kind == NudgeEvent::Kind::Permission ? "permission"
        : event.kind == NudgeEvent::Kind::Stop ? "stop" : "other";
    record.title = event.title;
    record.message = event.message;
    record.project = event.projectPath;
    record.session = event.sessionId;
    record.question = event.asksQuestion;
    if (event.isFeed()) {
        record.uid = uidFor(event.id);
        record.source = event.source;
        record.tag = event.tag;
        record.severity = NudgeEvent::severityName(event.severity);
        record.url = event.url;
        record.repo = event.repo;
        record.pull = event.pull;
        record.key = event.key;
        record.read = event.isRead;
    }
    return record;
}

std::optional<EventRecord> EventRecord::parse(const QByteArray &line)
{
    const QJsonObject json = QJsonDocument::fromJson(line).object();
    const double at = json["at"].toDouble();
    if (at <= 0 || !json["message"].isString())
        return std::nullopt;
    EventRecord record;
    record.at = QDateTime::fromMSecsSinceEpoch(qint64(at * 1000));
    for (const auto &[key, field] : textFields)
        record.*field = json[QLatin1String(key)].toString();
    for (const auto &[key, field] : flagFields)
        record.*field = json[QLatin1String(key)].toBool();
    record.pull = json["pr"].toInt();
    return record;
}

QByteArray EventRecord::toLine() const
{
    QJsonObject json{{"at", at.toMSecsSinceEpoch() / 1000.0}, {"agent", agent}, {"kind", kind},
                     {"title", title}, {"message", message}};
    for (const auto &[key, field] : textFields) {
        if (!(this->*field).isEmpty())
            json.insert(QLatin1String(key), this->*field);
    }
    for (const auto &[key, field] : flagFields) {
        if (this->*field)
            json.insert(QLatin1String(key), true);
    }
    if (pull)
        json.insert("pr", pull);
    return QJsonDocument(json).toJson(QJsonDocument::Compact) + '\n';
}

bool EventRecord::matches(const QString &query) const
{
    for (const QString &field : {message, title, agent, NudgeEvent::projectName(project), source, tag,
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
    event.source = source;
    if (!event.isFeed())
        return event;
    event.id = QUuid(uid);
    event.timestamp = at;
    event.title = title;
    event.message = message;
    event.tag = tag;
    event.severity = NudgeEvent::severityFrom(severity);
    event.url = NudgeEvent::webUrl(url);
    event.repo = repo;
    event.pull = pull;
    event.key = key;
    event.isRead = read;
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
    QHash<QString, qsizetype> places;   // from the oldest, which doesn't move
    for (const QByteArray &line : lines) {
        const auto record = EventRecord::parse(line);
        if (record && record->kind == markerKind) {
            const QJsonObject json = QJsonDocument::fromJson(line).object();
            if (const auto place = places.constFind(record->uid); place != places.cend()) {
                EventRecord &marked = m_records[m_records.size() - 1 - *place];
                marked.read = json["read"].toBool(marked.read);
                marked.removed = json["removed"].toBool(marked.removed);
            }
            continue;
        }
        if (record && record->at >= oldest && !record->uid.isEmpty())
            places.insert(record->uid, m_records.size());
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
    case ProjectRole:  return record.source.isEmpty() ? NudgeEvent::projectName(record.project) : record.toEvent().chip();
    case SourceRole:   return record.source;
    case TagRole:      return record.tag;
    case SeverityRole: return record.severity;
    case AgeRole:      return EventStore::ageLabel(record.at, QDateTime::currentDateTime());
    case QuestionRole: return record.question;
    }
    return {};
}

QHash<int, QByteArray> EventLog::roleNames() const
{
    return {{KindRole, "kind"}, {TitleRole, "title"}, {MessageRole, "message"},
            {ProjectRole, "project"}, {AgeRole, "age"}, {QuestionRole, "question"},
            {SourceRole, "source"}, {TagRole, "tag"}, {SeverityRole, "severity"}};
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
    write(record.toLine());
    filter();
}

void EventLog::write(const QByteArray &line)
{
    if (m_path.isEmpty())
        return;
    QDir().mkpath(QFileInfo(m_path).path());
    QFile file(m_path);
    if (file.open(QIODevice::Append))
        file.write(line);
}

void EventLog::mark(const QUuid &id, const QString &what, bool value)
{
    const QString uid = uidFor(id);
    // Nothing to note on an event that was never recorded.
    if (std::none_of(m_records.cbegin(), m_records.cend(), [&uid](const EventRecord &record) { return record.uid == uid; }))
        return;
    const QJsonObject json{{"at", QDateTime::currentMSecsSinceEpoch() / 1000.0}, {"agent", ""}, {"kind", markerKind},
                           {"title", ""}, {"message", ""}, {"uid", uid}, {what, value}};
    write(QJsonDocument(json).toJson(QJsonDocument::Compact) + '\n');
}

void EventLog::markRead(const QUuid &id, bool read)
{
    mark(id, "read", read);
}

void EventLog::markRemoved(const QUuid &id)
{
    mark(id, "removed", true);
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
