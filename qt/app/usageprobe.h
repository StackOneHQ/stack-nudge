#pragma once

#include "usage.h"

#include <QHash>
#include <QObject>

#include <functional>

// Asks every signed-in Claude Code and Codex, in Windows and in running WSL
// distros, what it has used.
class UsageProbe : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    void refresh();
    bool isBusy() const { return m_waiting > 0; }
    bool hasAnswered() const { return m_answered; }
    QList<UsageReading> readings() const;
    void showSample(const QList<UsageReading> &readings);

signals:
    void updated();

private:
    void askClaude(const QString &distro);
    void askCodex(const QString &distro);
    void finish(const QString &key, const UsageReading *reading);

    int m_waiting = 0;
    bool m_answered = false;
    QMap<QString, UsageReading> m_readings;
    QHash<QString, QString> m_plans;
    // Claude's limits are rate limited themselves, so after a refusal wait
    // twice as long each time.
    QHash<QString, int> m_refusals;
    QHash<QString, QDateTime> m_retryAt;
};
