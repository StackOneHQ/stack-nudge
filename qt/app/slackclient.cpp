#include "slackclient.h"

#include <QJsonDocument>
#include <QJsonObject>
#include <QNetworkReply>
#include <QUrlQuery>

namespace {

// Empty when Slack answered.
QString unanswered(const QNetworkReply &reply)
{
    const int status = reply.attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
    return status == 200 ? QString() : status ? QStringLiteral("Slack answered with an error (%1).").arg(status)
                                              : QStringLiteral("Couldn't reach Slack.");
}

}

QNetworkRequest SlackClient::request(const QUrl &url, const QString &token) const
{
    QNetworkRequest request(url);
    request.setHeader(QNetworkRequest::UserAgentHeader, "stack-nudge");
    request.setRawHeader("Authorization", "Bearer " + token.toUtf8());
    // The token goes to Slack and nowhere it might send us on to.
    request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::ManualRedirectPolicy);
    request.setTransferTimeout(15'000);
    return request;
}

void SlackClient::send(const QString &token, const QString &member, const QString &text, std::function<void(const QString &)> done)
{
    QNetworkRequest post = request(m_api.resolved(QUrl("chat.postMessage")), token);
    post.setHeader(QNetworkRequest::ContentTypeHeader, "application/json; charset=utf-8");
    // A member's ID for the channel opens the bot's own conversation with them.
    const QJsonObject body{{"channel", member}, {"text", text}};
    QNetworkReply *reply = m_network.post(post, QJsonDocument(body).toJson(QJsonDocument::Compact));
    connect(reply, &QNetworkReply::finished, this, [reply, done = std::move(done)] {
        reply->deleteLater();
        const QString problem = unanswered(*reply);
        done(problem.isEmpty() ? Slack::problem(reply->readAll()) : problem);
    });
}

void SlackClient::findMember(const QString &token, const QString &email, std::function<void(const Slack::Member &)> done)
{
    QUrl url = m_api.resolved(QUrl("users.lookupByEmail"));
    url.setQuery("email=" + QString::fromLatin1(QUrl::toPercentEncoding(email)));
    QNetworkReply *reply = m_network.get(request(url, token));
    connect(reply, &QNetworkReply::finished, this, [reply, done = std::move(done)] {
        reply->deleteLater();
        const QString problem = unanswered(*reply);
        done(problem.isEmpty() ? Slack::readMember(reply->readAll()) : Slack::Member{{}, {}, problem});
    });
}
