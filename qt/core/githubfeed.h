#pragma once

#include "nudgeevent.h"

#include <QByteArray>
#include <QHash>
#include <QJsonObject>
#include <QStringList>

// What changed on your pull requests and who wants your review, as events and
// as the PRs page's rows. A port of panel/GitHubFeed.swift and the rows in
// panel/PullRequestsView.swift; change them together.
namespace GitHubFeed {

struct Comment { QString id, author, body, url, state; bool bot = false; };

struct OwnPull
{
    int number = 0;
    QString title, url, repo, decision, mergeable, head, checks;
    bool draft = false;
    QList<Comment> threads, comments, reviews;
};

struct Request { QString at, from, to; };

struct RequestedPull
{
    int number = 0;
    QString title, url, repo, author, reviewedAt;
    QStringList people, teams;
    QList<Request> requests;
};

struct Snapshot
{
    QString login;
    QList<OwnPull> mine;
    QList<RequestedPull> requested;
};

// What the last check saw, kept in github-feed.json in the macOS app's format.
struct PullState
{
    QString decision, checks, mergeable, announcedHead;
    bool ready = false;
    // From a failing run until a passing one, across the pending runs between.
    std::optional<bool> failing;
};

struct State
{
    QHash<QString, PullState> pulls;
    QHash<QString, QDateTime> seen;

    static std::optional<State> parse(const QByteArray &json);
    QByteArray toJson() const;
};

struct Changes { QList<NudgeEvent> events; State state; };

struct Chip { QString text; QString tone; };
struct Row { bool review = false; QString title, label, url; QList<Chip> chips; };

// Sends a GraphQL request through gh, which holds the sign-in: nothing here
// ever sees a token. Prints nothing when gh is missing.
QByteArray ghScript(const QJsonObject &body);
// GitHub gives up on a request after ten seconds, which both lists at once can
// take with fifty or so pull requests, so each is asked for separately and
// yours a page at a time.
QJsonObject ownQuery(const QString &after = {});
QJsonObject requestedQuery(bool teamReviews);
// Adds an answer to the snapshot. Returns where its next page starts, empty on
// the last one, or nullopt when the request failed.
std::optional<QString> addAnswer(const QByteArray &response, Snapshot &snapshot);

// With no previous state, everything there is recorded and nothing announced.
Changes diff(const Snapshot &snapshot, const std::optional<State> &previous, const QDateTime &now);
// Yours first, then the ones to review: asked of you by name, then of a team.
QList<Row> rows(const Snapshot &snapshot, bool teamReviews, const QDateTime &now);

}
