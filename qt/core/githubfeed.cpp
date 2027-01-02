#include "githubfeed.h"

#include <QJsonArray>
#include <QJsonDocument>

#include <algorithm>

namespace {

using namespace GitHubFeed;

// An older re-request isn't worth a nudge.
constexpr qint64 recentRequestSeconds = 7 * 86'400;
constexpr qint64 seenSeconds = 30 * 86'400;

QList<QJsonObject> nodes(const QJsonValue &connection)
{
    QList<QJsonObject> found;
    for (const QJsonValue &node : connection.toObject()["nodes"].toArray()) {
        if (node.isObject())
            found.append(node.toObject());
    }
    return found;
}

Comment comment(const QJsonObject &json)
{
    const QJsonObject author = json["author"].toObject();
    return {json["id"].toString(), author["login"].toString(), json["body"].toString(), json["url"].toString(),
            json["state"].toString(), author["__typename"].toString() == "Bot"};
}

bool isFailing(const QString &checks)
{
    return checks == "FAILURE" || checks == "ERROR";
}

QString pullKey(const QString &repo, int number)
{
    return repo + u'#' + QString::number(number);
}

QString shortLabel(const QString &repo, int number)
{
    return pullKey(NudgeEvent::projectName(repo), number);
}

QString snippet(const QString &body)
{
    constexpr int limit = 140;
    const QString flat = body.simplified();
    return flat.size() > limit ? flat.left(limit - 1) + QChar(0x2026) : flat;
}

QString nameOf(const Comment &comment, const QString &fallback)
{
    return comment.author.isEmpty() ? fallback : comment.bot ? comment.author + " (bot)" : comment.author;
}

// Bots that link back or keep house on every pull request, and say nothing
// about the review.
bool isNoise(const QString &author)
{
    return author == "linear-code" || author == "github-actions";
}

struct Asked { QString at, by; bool again = false; };

std::optional<Asked> latestRequest(const RequestedPull &pull, const QString &login, const QDateTime &now)
{
    for (auto it = pull.requests.crbegin(); it != pull.requests.crend(); ++it) {
        if (it->to != login)
            continue;
        const QDateTime at = QDateTime::fromString(it->at, Qt::ISODate);
        if (!at.isValid())
            return std::nullopt;
        const QDateTime reviewed = QDateTime::fromString(pull.reviewedAt, Qt::ISODate);
        return Asked{it->at, it->from, reviewed.isValid() && reviewed < at && at.secsTo(now) < recentRequestSeconds};
    }
    return std::nullopt;
}

NudgeEvent feedEvent(const QString &tag, NudgeEvent::Severity severity, const QString &title, const QString &message,
                     const QString &url, const QString &repo, int number, const QString &key, const QDateTime &now)
{
    NudgeEvent event;
    event.source = "github";
    event.agent = event.sourceLabel();
    event.tag = tag;
    event.severity = severity;
    event.title = title;
    event.message = message;
    event.url = NudgeEvent::webUrl(url);
    event.repo = repo;
    event.pull = number;
    event.key = key;
    event.timestamp = now;
    return event;
}

}

QByteArray GitHubFeed::ghScript(const QJsonObject &body)
{
    return "PATH=\"$PATH:$HOME/.local/bin:/usr/local/bin:/home/linuxbrew/.linuxbrew/bin:/c/Program Files/GitHub CLI\"\n"
           "command -v gh >/dev/null || exit 0\n"
           "gh api graphql --hostname github.com --input - 2>/dev/null <<'STACKNUDGE'\n"
        + QJsonDocument(body).toJson(QJsonDocument::Compact) + "\nSTACKNUDGE\nexit 0\n";
}

// Everywhere on GitHub, with no organisation filter.
QJsonObject GitHubFeed::ownQuery(const QString &after)
{
    const QString author = "author{login __typename}";
    const QString fields = "number title url isDraft reviewDecision mergeable repository{nameWithOwner} "
        "commits(last:1){nodes{commit{oid statusCheckRollup{state}}}} "
        "reviewThreads(last:30){nodes{id comments(first:1){nodes{" + author + " body url}}}} "
        "comments(last:20){nodes{id " + author + " body url}} "
        "reviews(last:20){nodes{id state " + author + " body url}}";
    QJsonObject variables{{"search", "is:pr is:open author:@me archived:false"}};
    if (!after.isEmpty())
        variables.insert("after", after);
    return {{"query", "query($search:String!,$after:String){viewer{login} mine:search(query:$search,type:ISSUE,first:20,after:$after)"
                      "{pageInfo{hasNextPage endCursor} nodes{...on PullRequest{" + fields + "}}}}"},
            {"variables", variables}};
}

// Team requests are on nearly every pull request in some organisations, so
// they can be left out of the search, or they'd fill its 50 results and push
// direct ones out.
QJsonObject GitHubFeed::requestedQuery(bool teamReviews)
{
    const QString fields = "number title url author{login} repository{nameWithOwner} viewerLatestReview{submittedAt} "
        "reviewRequests(first:20){nodes{requestedReviewer{__typename ...on User{login} ...on Team{name slug}}}} "
        "timelineItems(itemTypes:[REVIEW_REQUESTED_EVENT],last:20){nodes{...on ReviewRequestedEvent"
        "{createdAt actor{login} requestedReviewer{...on User{login}}}}}";
    return {{"query", "query($search:String!){viewer{login} requested:search(query:$search,type:ISSUE,first:50)"
                      "{nodes{...on PullRequest{" + fields + "}}}}"},
            {"variables", QJsonObject{{"search", QString("is:pr is:open %1:@me archived:false")
                                                     .arg(teamReviews ? "review-requested" : "user-review-requested")}}}};
}

std::optional<QString> GitHubFeed::addAnswer(const QByteArray &response, Snapshot &snapshot)
{
    const QJsonObject data = QJsonDocument::fromJson(response).object()["data"].toObject();
    const QString login = data["viewer"].toObject()["login"].toString();
    // A search that failed is null. Read as empty, it would forget every pull
    // request and announce them all again next time.
    if (login.isEmpty() || !(data["mine"].isObject() || data["requested"].isObject()))
        return std::nullopt;
    snapshot.login = login;
    for (const QJsonObject &node : nodes(data["mine"])) {
        // {} stands for something the sign-in can't see.
        // One that moved between two pages comes twice.
        const QString url = node["url"].toString();
        if (url.isEmpty() || std::any_of(snapshot.mine.cbegin(), snapshot.mine.cend(),
                                         [&url](const OwnPull &known) { return known.url == url; }))
            continue;
        const QJsonObject commit = nodes(node["commits"]).value(0)["commit"].toObject();
        OwnPull pull{node["number"].toInt(), node["title"].toString(), url,
                     node["repository"].toObject()["nameWithOwner"].toString(), node["reviewDecision"].toString(),
                     node["mergeable"].toString(), commit["oid"].toString(),
                     commit["statusCheckRollup"].toObject()["state"].toString(), node["isDraft"].toBool(), {}, {}, {}};
        for (const QJsonObject &thread : nodes(node["reviewThreads"])) {
            const QList<QJsonObject> comments = nodes(thread["comments"]);
            if (comments.isEmpty())
                continue;
            Comment first = comment(comments.first());
            first.id = thread["id"].toString();
            pull.threads.append(first);
        }
        for (const QJsonObject &one : nodes(node["comments"]))
            pull.comments.append(comment(one));
        for (const QJsonObject &one : nodes(node["reviews"]))
            pull.reviews.append(comment(one));
        snapshot.mine.append(pull);
    }
    for (const QJsonObject &node : nodes(data["requested"])) {
        if (node["url"].toString().isEmpty())
            continue;
        RequestedPull pull{node["number"].toInt(), node["title"].toString(), node["url"].toString(),
                           node["repository"].toObject()["nameWithOwner"].toString(),
                           node["author"].toObject()["login"].toString(),
                           node["viewerLatestReview"].toObject()["submittedAt"].toString(), {}, {}, {}};
        for (const QJsonObject &request : nodes(node["reviewRequests"])) {
            const QJsonObject reviewer = request["requestedReviewer"].toObject();
            if (reviewer["__typename"].toString() == "Team")
                pull.teams.append(reviewer["name"].toString(reviewer["slug"].toString()));
            else if (const QString login = reviewer["login"].toString(); !login.isEmpty())
                pull.people.append(login);
        }
        for (const QJsonObject &request : nodes(node["timelineItems"]))
            pull.requests.append({request["createdAt"].toString(), request["actor"].toObject()["login"].toString(),
                                  request["requestedReviewer"].toObject()["login"].toString()});
        snapshot.requested.append(pull);
    }
    const QJsonObject page = data["mine"].toObject()["pageInfo"].toObject();
    return page["hasNextPage"].toBool() ? page["endCursor"].toString() : QString("");
}

std::optional<GitHubFeed::State> GitHubFeed::State::parse(const QByteArray &json)
{
    const QJsonDocument document = QJsonDocument::fromJson(json);
    if (!document.isObject())
        return std::nullopt;
    State state;
    const QJsonObject pulls = document["prs"].toObject();
    for (auto it = pulls.begin(); it != pulls.end(); ++it) {
        const QJsonObject saved = it->toObject();
        PullState pull{saved["decision"].toString(), saved["ci"].toString(), saved["mergeable"].toString(),
                       saved["checksSha"].toString(), saved["ready"].toBool(), std::nullopt};
        if (saved["ciFailing"].isBool())
            pull.failing = saved["ciFailing"].toBool();
        state.pulls.insert(it.key(), pull);
    }
    const QJsonObject seen = document["seen"].toObject();
    for (auto it = seen.begin(); it != seen.end(); ++it)
        state.seen.insert(it.key(), QDateTime::fromMSecsSinceEpoch(qint64(it->toDouble() * 1000)));
    return state;
}

QByteArray GitHubFeed::State::toJson() const
{
    QJsonObject savedPulls, savedSeen;
    for (auto it = pulls.cbegin(); it != pulls.cend(); ++it) {
        QJsonObject pull{{"ready", it->ready}};
        for (const auto &[key, value] : {std::pair{"decision", it->decision}, {"ci", it->checks},
                                         {"mergeable", it->mergeable}, {"checksSha", it->announcedHead}}) {
            if (!value.isEmpty())
                pull.insert(QLatin1String(key), value);
        }
        if (it->failing)
            pull.insert("ciFailing", *it->failing);
        savedPulls.insert(it.key(), pull);
    }
    for (auto it = seen.cbegin(); it != seen.cend(); ++it)
        savedSeen.insert(it.key(), it->toMSecsSinceEpoch() / 1000.0);
    return QJsonDocument(QJsonObject{{"prs", savedPulls}, {"seen", savedSeen}}).toJson(QJsonDocument::Compact);
}

GitHubFeed::Changes GitHubFeed::diff(const Snapshot &snapshot, const std::optional<State> &previous, const QDateTime &now)
{
    using Severity = NudgeEvent::Severity;
    const bool seeding = !previous;
    State state = previous.value_or(State());
    QList<NudgeEvent> events;
    const auto fresh = [&state, &now, seeding](const QString &id) {
        if (state.seen.contains(id))
            return false;
        state.seen.insert(id, now);
        return !seeding;
    };

    QHash<QString, PullState> open;
    for (const OwnPull &pull : snapshot.mine) {
        const QString key = pullKey(pull.repo, pull.number);
        const QString label = shortLabel(pull.repo, pull.number);
        const bool known = state.pulls.contains(key) && !seeding;
        const PullState before = state.pulls.value(key);
        const auto say = [&](const QString &tag, Severity severity, const QString &title, const QString &eventKey) {
            events.append(feedEvent(tag, severity, title, pull.title, pull.url, pull.repo, pull.number, eventKey, now));
        };

        // Every new thread, comment and review since the last check, as one row.
        QList<std::pair<Comment, Severity>> feedback;
        for (const Comment &thread : pull.threads) {
            if (thread.author != snapshot.login && fresh("thread:" + thread.id))
                feedback.append({thread, Severity::Action});
        }
        for (const Comment &one : pull.comments) {
            if (!one.id.isEmpty() && one.author != snapshot.login && !isNoise(one.author) && fresh("comment:" + one.id))
                feedback.append({one, Severity::Info});
        }
        for (const Comment &review : pull.reviews) {
            // An empty one only wraps threads already counted.
            const bool wrapper = review.state == "COMMENTED" && review.body.trimmed().isEmpty();
            if (review.author != snapshot.login && review.state != "PENDING" && review.state != "DISMISSED" && !wrapper
                && fresh("review:" + review.id))
                feedback.append({review, review.state == "CHANGES_REQUESTED" ? Severity::Action : Severity::Info});
        }
        if (!feedback.isEmpty()) {
            Severity severity = Severity::Info;
            QStringList names;
            Comment latest = feedback.last().first;
            QList<FeedMember> members;
            for (const auto &[one, weight] : feedback) {
                severity = std::max(severity, weight);
                if (const QString name = nameOf(one, "someone"); !names.contains(name))
                    names.append(name);
                if (!one.bot && !one.body.isEmpty())
                    latest = one;
                members.prepend({nameOf(one, "Someone") + " commented", snippet(one.body), NudgeEvent::webUrl(one.url), now});
            }
            NudgeEvent event = feedEvent("review", severity,
                feedback.size() == 1 ? QString("%1 commented on %2").arg(nameOf(latest, "Someone"), label)
                                     : QString("%1 new comments on %2 from %3").arg(feedback.size()).arg(label, names.join(", ")),
                snippet(latest.body), pull.url, pull.repo, pull.number, {}, now);
            event.members = members.mid(0, NudgeEvent::maxMembers);
            events.append(event);
        }

        // UNKNOWN is GitHub still working it out, so the last answer stands.
        const QString mergeable = pull.mergeable == "UNKNOWN" ? before.mergeable : pull.mergeable;
        const bool wasFailing = before.failing.value_or(isFailing(before.checks));
        PullState next{pull.decision, pull.checks, mergeable, before.announcedHead, before.ready, before.failing};
        if (isFailing(pull.checks))
            next.failing = true;
        else if (pull.checks == "SUCCESS")
            next.failing = false;
        else if (known)
            next.failing = wasFailing;
        bool saidGreen = false;

        if (known) {
            if (pull.decision != before.decision && pull.decision == "APPROVED")
                say("review", Severity::Info, label + " approved", "decision:" + key);
            if (pull.decision != before.decision && pull.decision == "CHANGES_REQUESTED")
                say("review", Severity::Action, label + " has changes requested", "decision:" + key);
            if (pull.checks != before.checks && isFailing(pull.checks)) {
                say("ci", Severity::Alert, "CI failing on " + label, "ci:" + key);
            } else if (pull.checks == "SUCCESS" && wasFailing) {
                say("ci", Severity::Info, "CI passing again on " + label, "ci:" + key);
                saidGreen = true;
            }
            // The same key, so the resolution clears the alert.
            if (mergeable == "CONFLICTING" && before.mergeable != "CONFLICTING")
                say("ci", Severity::Alert, "Merge conflict on " + label, "conflict:" + key);
            else if (mergeable == "MERGEABLE" && before.mergeable == "CONFLICTING")
                say("ci", Severity::Info, "Conflict resolved on " + label, "conflict:" + key);
        }

        const bool ready = !pull.draft && pull.decision == "APPROVED" && pull.checks == "SUCCESS" && mergeable == "MERGEABLE";
        if (ready && !before.ready && known) {
            say("ready", Severity::Action, label + " is ready to merge", "ready:" + key);
            saidGreen = true;
        }
        next.ready = ready;

        // Green checks, once for each commit, unless something above said so.
        if (pull.checks == "SUCCESS" && !pull.draft && !pull.head.isEmpty() && before.announcedHead != pull.head) {
            next.announcedHead = pull.head;
            if (known && !saidGreen)
                say("ci", Severity::Info, "Checks passed on " + label, "checks:" + key);
        }
        open.insert(key, next);
    }

    for (const RequestedPull &pull : snapshot.requested) {
        // A team's request shows on the PRs page, without a nudge.
        if (!pull.people.contains(snapshot.login))
            continue;
        const QString key = pullKey(pull.repo, pull.number);
        const auto asked = latestRequest(pull, snapshot.login, now);
        const bool again = asked && asked->again;
        // Each time it's asked again after a review notifies once more.
        if (!fresh("review-requested:" + key + (again ? ":again:" + asked->at : QString())))
            continue;
        const QString who = asked && !asked->by.isEmpty() ? asked->by : pull.author.isEmpty() ? "Someone" : pull.author;
        events.append(feedEvent("review-request", Severity::Action,
                                QString(again ? "%1 asked for your review again on %2" : "%1 asked for your review on %2")
                                    .arg(who, shortLabel(pull.repo, pull.number)),
                                pull.title, pull.url, pull.repo, pull.number, "review-request:" + key, now));
    }

    state.pulls = open;
    state.seen.removeIf([&now](const auto &seen) { return seen.value().secsTo(now) >= seenSeconds; });
    return {events, state};
}

QList<GitHubFeed::Row> GitHubFeed::rows(const Snapshot &snapshot, bool teamReviews, const QDateTime &now)
{
    QList<Row> rows;
    for (const OwnPull &pull : snapshot.mine) {
        QList<Chip> chips;
        // A decision outranks being a draft.
        if (pull.decision == "CHANGES_REQUESTED")    chips.append(Chip{"Changes requested", "bad"});
        else if (pull.decision == "APPROVED")        chips.append(Chip{"Approved", "good"});
        else if (pull.draft)                         chips.append(Chip{"Draft", "neutral"});
        else                                         chips.append(Chip{"In review", "review"});
        if (pull.checks == "SUCCESS")                chips.append(Chip{"CI passing", "good"});
        else if (isFailing(pull.checks))             chips.append(Chip{"CI failing", "bad"});
        else if (!pull.checks.isEmpty())             chips.append(Chip{"CI running", "neutral"});
        if (pull.mergeable == "CONFLICTING")         chips.append(Chip{"Conflict", "bad"});
        rows.append({false, pull.title, shortLabel(pull.repo, pull.number), pull.url, chips});
    }
    QList<Row> viaTeam;
    for (const RequestedPull &pull : snapshot.requested) {
        QList<Chip> chips{{"Requested", "requested"}};
        const bool direct = pull.people.contains(snapshot.login);
        if (direct) {
            const auto asked = latestRequest(pull, snapshot.login, now);
            const QString who = asked && !asked->by.isEmpty() ? asked->by : pull.author;
            if (!who.isEmpty())
                chips.append(asked && asked->again ? Chip{"asked again by " + who, "attention"} : Chip{"from " + who, "neutral"});
        } else {
            for (const QString &team : pull.teams)
                chips.append(Chip{"team: " + team, "neutral"});
            if (!pull.author.isEmpty())
                chips.append(Chip{"by " + pull.author, "neutral"});
        }
        (direct ? rows : viaTeam).append({true, pull.title, shortLabel(pull.repo, pull.number), pull.url, chips});
    }
    return teamReviews ? rows + viaTeam : rows;
}
