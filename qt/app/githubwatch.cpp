#include "githubwatch.h"

#include "wsl.h"

#include <QDir>
#include <QFileInfo>
#include <QSaveFile>

namespace {
constexpr int maxPages = 5;
}

GitHubWatch::GitHubWatch(const QString &statePath, QObject *parent) : QObject(parent), m_statePath(statePath) {}

void GitHubWatch::refresh(bool teamReviews)
{
    if (m_busy)
        return;
    m_busy = true;
    Wsl::runningDistros(this, [this, teamReviews, round = m_round](const QStringList &distros) {
        QStringList places = QStringList{QString()} + distros;
        if (places.removeOne(m_place))
            places.prepend(m_place);
        tryNext(places, round, teamReviews);
    });
}

void GitHubWatch::tryNext(QStringList places, int round, bool teamReviews)
{
    if (round != m_round)
        return;
    if (places.isEmpty()) {
        m_busy = false;
        m_answered = true;
        emit updated();
        return;
    }
    const QString place = places.takeFirst();
    const auto failed = [this, places, round, teamReviews] { tryNext(places, round, teamReviews); };
    ask(place, round, GitHubFeed::requestedQuery(teamReviews), [this, place, round, failed](const QByteArray &answer) {
        GitHubFeed::Snapshot snapshot;
        if (GitHubFeed::addAnswer(answer, snapshot))
            askForOwn(place, round, snapshot, {}, 1, failed);
        else
            failed();
    });
}

void GitHubWatch::ask(const QString &place, int round, const QJsonObject &query, std::function<void(const QByteArray &)> done)
{
    Wsl::shell(place, GitHubFeed::ghScript(query), 30'000, this, [this, round, done = std::move(done)](const QByteArray &answer) {
        if (round == m_round)
            done(answer);
    });
}

void GitHubWatch::askForOwn(const QString &place, int round, const GitHubFeed::Snapshot &sofar, const QString &after, int page,
                            std::function<void()> failed)
{
    ask(place, round, GitHubFeed::ownQuery(after), [=, this](const QByteArray &answer) {
        GitHubFeed::Snapshot snapshot = sofar;
        const auto next = GitHubFeed::addAnswer(answer, snapshot);
        if (!next) {
            failed();
        } else if (!next->isEmpty() && page < maxPages) {
            askForOwn(place, round, snapshot, *next, page + 1, failed);
        } else {
            m_place = place;
            m_busy = false;
            m_answered = true;
            take(snapshot);
        }
    });
}

void GitHubWatch::take(const GitHubFeed::Snapshot &snapshot)
{
    std::optional<GitHubFeed::State> previous;
    if (QFile file(m_statePath); file.open(QIODevice::ReadOnly))
        previous = GitHubFeed::State::parse(file.readAll());
    const GitHubFeed::Changes changes = GitHubFeed::diff(snapshot, previous, QDateTime::currentDateTime());
    QDir().mkpath(QFileInfo(m_statePath).path());
    QSaveFile file(m_statePath);
    // Announced only once it's noted, or it would be announced every time.
    const bool saved = file.open(QIODevice::WriteOnly) && file.write(changes.state.toJson()) >= 0 && file.commit();
    m_snapshot = snapshot;
    emit updated();
    if (saved && !changes.events.isEmpty())
        emit changed(changes.events);
}

void GitHubWatch::stop()
{
    ++m_round;
    m_busy = false;
    m_answered = false;
    m_snapshot.reset();
    emit updated();
}

void GitHubWatch::showSample(const GitHubFeed::Snapshot &snapshot)
{
    m_snapshot = snapshot;
    m_answered = true;
    emit updated();
}
