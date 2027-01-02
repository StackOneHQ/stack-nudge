#pragma once

#include "nudgeevent.h"

#include <QSet>
#include <QStringList>

// Which rows Events shows: a chip for Questions and Done, the turns agents
// ended, and one for each of a feed's tags. Never saved, or a chip left off
// yesterday would hide today's news.
class EventFilter
{
public:
    // The chip a row goes by; empty for one nothing may hide. That's every
    // permission prompt: an agent is stuck until it's answered.
    static QString keyOf(const NudgeEvent &event);
    static QString labelOf(const QString &key);
    // The chips for these events, in order, an agent's first.
    static QStringList keysIn(const QList<NudgeEvent> &events);

    bool shows(const QString &key) const { return !m_hidden.contains(key); }
    bool shows(const NudgeEvent &event) const { return shows(keyOf(event)); }
    bool showsAll(const QStringList &keys) const;

    void toggle(const QString &key);
    void showOnly(const QString &key, const QStringList &keys);
    // Everything off if it was all on, otherwise everything on.
    void toggleAll(const QStringList &keys);

private:
    QSet<QString> m_hidden;
};
