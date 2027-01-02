#pragma once

#include "slack.h"

#include <QNetworkAccessManager>
#include <QObject>
#include <QUrl>

#include <functional>

// The two things asked of Slack. Nothing is retried: a nudge that arrives late
// is no use.
class SlackClient : public QObject
{
    Q_OBJECT

public:
    explicit SlackClient(const QUrl &api = QUrl("https://slack.com/api/"), QObject *parent = nullptr)
        : QObject(parent), m_api(api) {}

    // A direct message from the bot. `done` gets what went wrong, or nothing.
    void send(const QString &token, const QString &member, const QString &text, std::function<void(const QString &)> done);
    void findMember(const QString &token, const QString &email, std::function<void(const Slack::Member &)> done);

private:
    QNetworkRequest request(const QUrl &url, const QString &token) const;

    QNetworkAccessManager m_network;
    QUrl m_api;
};
