#pragma once

#include <QByteArray>
#include <QDateTime>
#include <QHash>
#include <QJsonObject>
#include <QList>
#include <QString>
#include <QStringList>

#include <optional>

// What one agent session did on one branch, as of its last finished turn.
struct Handoff
{
    QString sessionId;
    QString agent;
    QString distro;         // where the repo is; empty on this computer itself
    QString repo;
    QString branch;
    QString ticket;
    QString model;
    qint64 tokens = 0;      // context growth added up across compactions
    qint64 lastReading = 0;
    QString head;
    int files = 0;          // not committed when the turn ended
    int insertions = 0;
    int deletions = 0;
    QDateTime createdAt;
    QDateTime updatedAt;

    QString id() const { return sessionId + u'\n' + branch; }
    QString branchKey() const { return distro + u'\n' + repo + u'\n' + branch; }
    QString repoName() const;
    void addReading(qint64 reading);
};

// ~/.stack-nudge/handoffs.jsonl, a line per session and branch, in the macOS
// app's format. 90 days and 1,000 lines.
class HandoffLedger
{
public:
    explicit HandoffLedger(const QString &path = {}, const QDateTime &now = QDateTime::currentDateTime());

    // Newest first.
    const QList<Handoff> &all() const { return m_records; }
    void record(Handoff handoff, qint64 reading);
    void remove(const QStringList &branchKeys);

private:
    void prune(const QDateTime &now);
    void save() const;

    QString m_path;
    QList<Handoff> m_records;
};

struct PullRequest
{
    enum class State { Open, Closed, Merged };
    enum class Checks { None, Pending, Passing, Failing };

    int number = 0;
    QString url = {};
    State state = State::Open;
    bool draft = false;
    Checks checks = Checks::None;
};

// Whether the work shipped: what git and GitHub say about each branch, and the
// Outcomes page's two views of it.
namespace Outcomes {

enum class Status { Clean, NeedsReview, Committed, Pushed, Merged };
QString statusLabel(Status status);

// "ENG-123" from eng-123/fix-login, else from anywhere in the branch or the
// branch's own last commit.
QString ticketFor(const QString &branch, const QString &commitSubject = {});

// Scripts for a repo's own shell: `sh` in WSL, Git's in Windows. The first
// describes a session's folder as its turn ends, the second every branch.
QByteArray captureScript(const QString &folder, const QString &agent, const QString &sessionId);
struct Capture { Handoff handoff; qint64 reading = 0; };
std::optional<Capture> parseCapture(const QByteArray &output);

QByteArray statusScript(const QList<Handoff> &newestPerBranch);
struct Report
{
    QHash<QString, Status> byBranch;    // by Handoff::branchKey
    QHash<QString, QString> remotes;    // repo to "owner/name" on github.com
};
Report parseStatus(const QByteArray &output, const QList<Handoff> &asked);

// Pull requests through the gh CLI, which keeps its token to itself.
QByteArray pullRequestScript(const QString &slug, const QStringList &branches);
QHash<QString, PullRequest> parsePullRequests(const QByteArray &output, const QStringList &branches);

struct State
{
    QHash<QString, Status> status;
    QHash<QString, PullRequest> pulls;
    // A squash merge only shows in the pull request.
    std::optional<Status> of(const QString &branchKey) const;
};

struct Branch
{
    QString key, name;
    int sessions = 0;
    qint64 tokens = 0;
    int files = 0, insertions = 0, deletions = 0;
};
struct Group
{
    QString label;
    bool isTicket = false;
    QStringList repos, agents;
    int sessions = 0;
    qint64 tokens = 0;
    QDateTime updatedAt;
    QList<Branch> branches;

    bool isShipped(const State &state) const;
};
// By ticket, and by repo where there's none.
QList<Group> groups(const QList<Handoff> &newestFirst);
QList<Handoff> newestPerBranch(const QList<Handoff> &newestFirst);

enum class Bucket { Shipped, InFlight, Abandoned };
struct Share { QString label; qint64 tokens = 0; qint64 shipped = 0; };
struct Top { QString label, url; qint64 tokens = 0; Bucket bucket = Bucket::InFlight; std::optional<Status> status; };
struct Summary
{
    qint64 tokens = 0;
    qint64 byBucket[3] = {};
    int sessions = 0;
    int tickets = 0;
    QList<Share> agents, models;
    QList<Top> top;
};
Summary summarize(const QList<Handoff> &newestFirst, const State &state, int days, const QDateTime &now);

}
