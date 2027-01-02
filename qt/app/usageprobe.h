#pragma once

#include "logins.h"
#include "usage.h"

#include <QHash>
#include <QObject>

#include <functional>

// Asks every signed-in Claude Code and Codex, on this computer and in
// running WSL distros, what it has used: each login, when there's more than one.
class UsageProbe : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    // Folders to ask about as well, as they are in the config.
    void setFolders(const QString &claude, const QString &codex) { m_claudeFolders = claude; m_codexFolders = codex; }
    void refresh();
    bool isBusy() const { return m_waiting > 0; }
    bool hasAnswered() const { return m_answered; }
    QList<UsageReading> readings() const;
    void showSample(const QList<UsageReading> &readings);

signals:
    void updated();

private:
    void askOthers(const QString &distro, const QList<Logins::Login> &logins);
    // `folder` is empty for the usual login.
    void askClaude(const QString &distro, const QString &folder = {});
    void askCodex(const QString &distro, const QString &folder = {});
    void finish(const QString &key, const UsageReading *reading);

    QString m_claudeFolders;
    QString m_codexFolders;
    QHash<QString, QDateTime> m_askedAt;    // the other logins
    int m_waiting = 0;
    bool m_answered = false;
    QMap<QString, UsageReading> m_readings;
    QHash<QString, QString> m_plans;
    // Claude's limits are rate limited themselves, so after a refusal wait
    // twice as long each time.
    QHash<QString, int> m_refusals;
    QHash<QString, QDateTime> m_retryAt;
};
