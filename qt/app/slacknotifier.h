#pragma once

#include "secretstore.h"
#include "settingsmodel.h"
#include "slackclient.h"

// Sends nudges to you on Slack when you're away, and sets that up. The bot
// token is kept in Windows' Credential Manager and never in the config.
class SlackNotifier : public QObject
{
    Q_OBJECT

public:
    SlackNotifier(Config &config, SettingsModel &settings, QObject *parent = nullptr,
                  const QString &secretName = QStringLiteral("stack-nudge-slack"),
                  const QUrl &api = QUrl("https://slack.com/api/"));

    // Reads the token, first taking in one left in the config by a setup script.
    void start();
    void notify(const NudgeEvent &event, const QString &name, bool isSessionMuted, bool isReminder);
    // Every few seconds, to notice you coming back.
    void tick();

    void paste(const QString &text);
    // Finds your member ID from your git email.
    void findMe();
    void sendTest();

    static qint64 idleSeconds();

signals:
    void said(const QString &notice);

private:
    void setMember(const QString &id, const QString &name);
    void lookUp(const QStringList &places);
    void showRows();
    QString member() const { return m_config.text("STACKNUDGE_SLACK_MEMBER_ID"); }

    Config &m_config;
    SettingsModel &m_settings;
    SecretStore m_secret;
    SlackClient m_client;
    Slack::StopLimit m_stops;
    QString m_token;
    QString m_memberName;
    QString m_problem;      // with the last message
};
