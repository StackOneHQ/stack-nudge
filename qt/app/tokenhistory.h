#pragma once

#include "transcripts.h"

#include <QElapsedTimer>
#include <QHash>
#include <QObject>

#include <algorithm>
#include <memory>

// Reads the last day of token use from the transcripts on this computer and in
// every running distro.
class TokenHistory : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    void refresh();
    bool isBusy() const { return m_waiting > 0; }
    bool hasAnswered() const { return m_answered; }
    QList<TokenTurn> turns(const QString &agent) const;
    // Long enough that reading never takes more than a small part of the time.
    int secondsBetween() const { return std::max(60, m_lastSeconds * 20); }
    void showSample(const UsageHistory::Turns &turns);

signals:
    void updated();

private:
    void finish(const QString &place, const UsageHistory::Turns &turns);

    // A distro that has stopped keeps its last answer.
    QHash<QString, UsageHistory::Turns> m_places;
    // Only touched by the one reading thread there is at a time.
    std::shared_ptr<Transcripts> m_transcripts = std::make_shared<Transcripts>();
    QElapsedTimer m_started;
    int m_lastSeconds = 0;
    int m_waiting = 0;
    bool m_answered = false;
};
