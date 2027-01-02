#include "outcomeprobe.h"

#include "wsl.h"

namespace {
// Keeps any one request small enough to lose.
constexpr int branchesPerQuery = 25;
}

OutcomeProbe::OutcomeProbe(const QString &ledgerPath, QObject *parent) : QObject(parent), m_ledger(ledgerPath) {}

void OutcomeProbe::capture(const QString &distro, const QString &folder, const QString &agent, const QString &sessionId)
{
    if (folder.isEmpty() || sessionId.isEmpty())
        return;
    Wsl::shell(distro, Outcomes::captureScript(folder, agent, sessionId), 15'000, this,
               [this, distro, agent, sessionId](const QByteArray &output) {
        // Not in a git repo, which is fine: there's no branch to follow.
        auto capture = Outcomes::parseCapture(output);
        if (!capture)
            return;
        capture->handoff.distro = distro;
        capture->handoff.agent = agent;
        capture->handoff.sessionId = sessionId;
        capture->handoff.updatedAt = QDateTime::currentDateTime();
        m_ledger.record(capture->handoff, capture->reading);
        emit captured();
        emit updated();
    });
}

void OutcomeProbe::refresh(bool withPullRequests)
{
    if (isBusy())
        return;
    m_waiting = 1;
    Wsl::runningDistros(this, [this, withPullRequests](const QStringList &distros) {
        QHash<QString, QList<Handoff>> places;
        for (const Handoff &handoff : Outcomes::newestPerBranch(m_ledger.all())) {
            // A stopped distro's branches keep what was last known of them.
            if (handoff.distro.isEmpty() || distros.contains(handoff.distro))
                places[handoff.distro].append(handoff);
        }
        for (auto it = places.cbegin(); it != places.cend(); ++it) {
            ++m_waiting;
            const QString distro = it.key();
            const QList<Handoff> handoffs = it.value();
            Wsl::shell(distro, Outcomes::statusScript(handoffs), 60'000, this,
                       [this, distro, handoffs, withPullRequests](const QByteArray &output) {
                const Outcomes::Report report = Outcomes::parseStatus(output, handoffs);
                m_state.status.insert(report.byBranch);
                if (withPullRequests)
                    askGitHub(distro, handoffs, report);
                finish();
            });
        }
        if (!withPullRequests)
            m_state.pulls.clear();
        finish();
    });
}

void OutcomeProbe::askGitHub(const QString &distro, const QList<Handoff> &handoffs, const Outcomes::Report &report)
{
    // Branch to the keys it goes by: two checkouts can share a repo.
    QHash<QString, QHash<QString, QStringList>> bySlug;
    for (const Handoff &handoff : handoffs) {
        const QString slug = report.remotes.value(handoff.distro + u'\n' + handoff.repo);
        if (!slug.isEmpty() && handoff.branch != "HEAD" && handoff.branch != "main" && handoff.branch != "master")
            bySlug[slug][handoff.branch].append(handoff.branchKey());
    }
    for (auto repo = bySlug.cbegin(); repo != bySlug.cend(); ++repo) {
        const QStringList all = repo->keys();
        for (qsizetype i = 0; i < all.size(); i += branchesPerQuery) {
            const QStringList branches = all.mid(i, branchesPerQuery);
            const QHash<QString, QStringList> keys = repo.value();
            ++m_waiting;
            Wsl::shell(distro, Outcomes::pullRequestScript(repo.key(), branches), 30'000, this,
                       [this, branches, keys](const QByteArray &output) {
                const auto pulls = Outcomes::parsePullRequests(output, branches);
                for (auto pull = pulls.cbegin(); pull != pulls.cend(); ++pull) {
                    for (const QString &key : keys[pull.key()])
                        m_state.pulls.insert(key, *pull);
                }
                finish();
            });
        }
    }
}

void OutcomeProbe::finish()
{
    --m_waiting;
    emit updated();
}

void OutcomeProbe::showSample(const QList<Handoff> &handoffs, const Outcomes::State &state)
{
    for (const Handoff &handoff : handoffs)
        m_ledger.record(handoff, handoff.tokens);
    m_state = state;
    emit updated();
}
