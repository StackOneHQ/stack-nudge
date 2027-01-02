#include "eventfilter.h"

#include <algorithm>

namespace {

// No feed is expected to use a tag with this prefix.
const QString question = QStringLiteral("agent:question");
const QString done = QStringLiteral("agent:done");

}

QString EventFilter::keyOf(const NudgeEvent &event)
{
    if (event.isFeed())
        return event.tag.trimmed().isEmpty() ? QStringLiteral("other") : event.tag.trimmed();
    if (event.kind != NudgeEvent::Kind::Stop)
        return {};
    return event.asksQuestion ? question : done;
}

QString EventFilter::labelOf(const QString &key)
{
    if (key == question)
        return QStringLiteral("Questions");
    if (key == done)
        return QStringLiteral("Done");
    static const QSet<QString> acronyms{"ci", "pr", "ai", "ui", "api", "mcp"};
    QStringList words = key.split(u'-', Qt::SkipEmptyParts);
    for (QString &word : words) {
        if (acronyms.contains(word.toLower()))
            word = word.toUpper();
    }
    const QString label = words.join(u' ');
    return label.left(1).toUpper() + label.mid(1);
}

QStringList EventFilter::keysIn(const QList<NudgeEvent> &events)
{
    QSet<QString> found;
    for (const NudgeEvent &event : events)
        found.insert(keyOf(event));
    found.remove({});
    QStringList keys;
    for (const QString &key : {question, done}) {
        if (found.remove(key))
            keys.append(key);
    }
    QStringList tags = found.values();
    std::sort(tags.begin(), tags.end(), [](const QString &a, const QString &b) { return labelOf(a) < labelOf(b); });
    return keys + tags;
}

bool EventFilter::showsAll(const QStringList &keys) const
{
    return std::all_of(keys.cbegin(), keys.cend(), [this](const QString &key) { return shows(key); });
}

void EventFilter::toggle(const QString &key)
{
    if (!m_hidden.remove(key))
        m_hidden.insert(key);
}

void EventFilter::showOnly(const QString &key, const QStringList &keys)
{
    m_hidden = QSet<QString>(keys.cbegin(), keys.cend());
    m_hidden.remove(key);
}

void EventFilter::toggleAll(const QStringList &keys)
{
    m_hidden = showsAll(keys) ? QSet<QString>(keys.cbegin(), keys.cend()) : QSet<QString>();
}
