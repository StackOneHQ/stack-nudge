#pragma once

#include "githubfeed.h"

#include <QObject>

#include <functional>

// Asks GitHub what changed, through gh wherever it's signed in: on this
// computer or in a distro that's running.
class GitHubWatch : public QObject
{
    Q_OBJECT

public:
    explicit GitHubWatch(const QString &statePath, QObject *parent = nullptr);

    void refresh(bool teamReviews);
    // Forgets what it has, for when it's turned off.
    void stop();
    bool isBusy() const { return m_busy; }
    bool hasAnswered() const { return m_answered; }
    const std::optional<GitHubFeed::Snapshot> &snapshot() const { return m_snapshot; }
    void showSample(const GitHubFeed::Snapshot &snapshot);

signals:
    void updated();
    // Newest last.
    void changed(const QList<NudgeEvent> &events);

private:
    void tryNext(QStringList places, int round, bool teamReviews);
    // One request after another: the reviews first, then yours by the page.
    void ask(const QString &place, int round, const QJsonObject &query, std::function<void(const QByteArray &)> done);
    void askForOwn(const QString &place, int round, const GitHubFeed::Snapshot &sofar, const QString &after, int page,
                   std::function<void()> failed);
    void take(const GitHubFeed::Snapshot &snapshot);

    QString m_statePath;
    std::optional<GitHubFeed::Snapshot> m_snapshot;
    // Where gh answered last, so the others aren't asked again.
    QString m_place;
    bool m_busy = false;
    bool m_answered = false;
    // An answer that was asked for before it was turned off is dropped.
    int m_round = 0;
};
