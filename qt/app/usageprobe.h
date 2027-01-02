#pragma once

#include "logins.h"
#include "transcripts.h"
#include "usage.h"

#include <QHash>
#include <QObject>

#include <functional>
#include <memory>

// Asks every signed-in Claude Code, Codex and Antigravity, on this computer and
// in running WSL distros, what it has used: each login of the first two, when
// there's more than one. pi has no limits, so its transcripts are added up.
class UsageProbe : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    // Folders to ask about as well, as they are in the config.
    void setFolders(const QString &claude, const QString &codex) { m_claudeFolders = claude; m_codexFolders = codex; }
    void setPiBudget(const Usage::PiBudget &budget);
    // Whether pi has done anything lately, and so whether a budget is any use.
    bool hasPi() const;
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
    void askAgy(const QString &distro);
    void askPi(const QString &distro);
    void updatePi();
    void finish(const QString &key, const UsageReading *reading);

    QString m_claudeFolders;
    QString m_codexFolders;
    QHash<QString, QDateTime> m_askedAt;    // the other logins
    Usage::PiBudget m_piBudget;
    QHash<QString, QList<TokenTurn>> m_pi;  // by distro; one budget for them all
    std::shared_ptr<Transcripts> m_transcripts = std::make_shared<Transcripts>();
    int m_waiting = 0;
    bool m_answered = false;
    QMap<QString, UsageReading> m_readings;
    QHash<QString, QString> m_plans;
    // Claude's limits are rate limited themselves, so after a refusal wait
    // twice as long each time.
    QHash<QString, int> m_refusals;
    QHash<QString, QDateTime> m_retryAt;
};
