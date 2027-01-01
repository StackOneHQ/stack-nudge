#include "outcomes.h"

#include "nudgeevent.h"
#include "sessionlaunch.h"
#include "agentsession.h"

#include <QFile>
#include <QJsonArray>
#include <QJsonDocument>
#include <QRegularExpression>
#include <QSaveFile>
#include <QDir>
#include <QFileInfo>
#include <QSet>

#include <algorithm>

namespace {

constexpr int maxAgeDays = 90;
constexpr int maxRecords = 1000;
constexpr qint64 compactedDrop = 20'000;
constexpr int abandonedAfterDays = 14;
constexpr int topCount = 6;

QString quoted(QString text)
{
    return u'\'' + text.replace(u'\'', "'\\''") + u'\'';
}

QJsonObject toJson(const Handoff &h)
{
    QJsonObject json{{"id", h.id()}, {"agent", h.agent}, {"createdAt", h.createdAt.toUTC().toString(Qt::ISODate)},
                     {"updatedAt", h.updatedAt.toUTC().toString(Qt::ISODate)}, {"filesChanged", h.files},
                     {"insertions", h.insertions}, {"deletions", h.deletions}, {"repoRoot", h.repo}, {"branch", h.branch}};
    const auto put = [&json](const char *key, const QString &value) {
        if (!value.isEmpty())
            json.insert(QLatin1String(key), value);
    };
    put("ticket", h.ticket);
    put("model", h.model);
    put("headCommit", h.head);
    put("distro", h.distro);
    if (h.tokens > 0) {
        json.insert("contextTokens", h.tokens);
        json.insert("lastContextReading", h.lastReading);
    }
    return json;
}

Handoff fromJson(const QJsonObject &json)
{
    Handoff h;
    h.sessionId = json["id"].toString().section(u'\n', 0, 0);
    h.agent = json["agent"].toString();
    h.distro = json["distro"].toString();
    h.repo = json["repoRoot"].toString();
    h.branch = json["branch"].toString();
    h.ticket = json["ticket"].toString();
    h.model = json["model"].toString();
    h.tokens = json["contextTokens"].toInteger();
    h.lastReading = json["lastContextReading"].toInteger();
    h.head = json["headCommit"].toString();
    h.files = json["filesChanged"].toInt();
    h.insertions = json["insertions"].toInt();
    h.deletions = json["deletions"].toInt();
    h.createdAt = QDateTime::fromString(json["createdAt"].toString(), Qt::ISODate);
    h.updatedAt = QDateTime::fromString(json["updatedAt"].toString(), Qt::ISODate);
    return h;
}

// Shared by both scripts. An agent's turn shouldn't wait on our locks.
constexpr auto gitPrelude = R"SH(
export GIT_OPTIONAL_LOCKS=0 LC_ALL=C
sha() { git rev-parse --verify --quiet "$1^{commit}" 2>/dev/null; }
base() { for c in main master origin/main origin/master upstream/main upstream/master; do sha "$c" && return; done; }
)SH";

QString agentLabel(const QString &agent)
{
    return agent.isEmpty() ? agent : agent.front().toUpper() + agent.mid(1);
}

template<typename List>
void addOnce(List &list, const QString &value)
{
    if (!value.isEmpty() && !list.contains(value))
        list.append(value);
}

Outcomes::Bucket bucketFor(std::optional<Outcomes::Status> status, const QDateTime &lastActivity, const QDateTime &now)
{
    using Outcomes::Status;
    if (!status || *status == Status::Clean)
        return Outcomes::Bucket::InFlight;
    if (*status == Status::Merged || *status == Status::Pushed)
        return Outcomes::Bucket::Shipped;
    return lastActivity.daysTo(now) > abandonedAfterDays ? Outcomes::Bucket::Abandoned : Outcomes::Bucket::InFlight;
}

}

QString Handoff::repoName() const
{
    return NudgeEvent::projectName(repo);
}

// A reading is how full the context is now. Growth is work; a big drop is a
// compaction, after which it starts growing again.
void Handoff::addReading(qint64 reading)
{
    if (reading <= 0)
        return;
    if (lastReading <= 0) {
        tokens = std::max(tokens, reading);
        lastReading = reading;
    } else if (reading > lastReading) {
        tokens += reading - lastReading;
        lastReading = reading;
    } else if (lastReading - reading >= compactedDrop) {
        lastReading = reading;
    }
}

HandoffLedger::HandoffLedger(const QString &path, const QDateTime &now) : m_path(path)
{
    QFile file(path);
    if (path.isEmpty() || !file.open(QIODevice::ReadOnly))
        return;
    for (const QByteArray &line : file.readAll().split('\n')) {
        const Handoff handoff = fromJson(QJsonDocument::fromJson(line).object());
        if (!handoff.sessionId.isEmpty() && handoff.updatedAt.isValid())
            m_records.append(handoff);
    }
    prune(now);
}

void HandoffLedger::record(Handoff handoff, qint64 reading)
{
    handoff.createdAt = handoff.updatedAt;
    for (qsizetype i = 0; i < m_records.size(); ++i) {
        if (m_records[i].id() != handoff.id())
            continue;
        const Handoff old = m_records.takeAt(i);
        handoff.createdAt = old.createdAt;
        handoff.tokens = old.tokens;
        handoff.lastReading = old.lastReading;
        // Not finding the model doesn't mean there wasn't one.
        if (handoff.model.isEmpty())
            handoff.model = old.model;
        break;
    }
    handoff.addReading(reading);
    m_records.append(handoff);
    prune(handoff.updatedAt);
    save();
}

void HandoffLedger::remove(const QStringList &branchKeys)
{
    if (m_records.removeIf([&branchKeys](const Handoff &h) { return branchKeys.contains(h.branchKey()); }))
        save();
}

void HandoffLedger::prune(const QDateTime &now)
{
    m_records.removeIf([&now](const Handoff &h) { return h.updatedAt < now.addDays(-maxAgeDays); });
    std::stable_sort(m_records.begin(), m_records.end(),
                     [](const Handoff &a, const Handoff &b) { return a.updatedAt > b.updatedAt; });
    if (m_records.size() > maxRecords)
        m_records.resize(maxRecords);
}

void HandoffLedger::save() const
{
    if (m_path.isEmpty())
        return;
    QDir().mkpath(QFileInfo(m_path).path());
    QSaveFile file(m_path);
    if (!file.open(QIODevice::WriteOnly))
        return;
    for (const Handoff &handoff : m_records)
        file.write(QJsonDocument(toJson(handoff)).toJson(QJsonDocument::Compact) + '\n');
    file.commit();
}

QString Outcomes::statusLabel(Status status)
{
    switch (status) {
    case Status::Clean:       return "clean";
    case Status::NeedsReview: return "needs review";
    case Status::Committed:   return "committed";
    case Status::Pushed:      return "pushed";
    case Status::Merged:      return "merged";
    }
    return {};
}

QString Outcomes::ticketFor(const QString &branch, const QString &commitSubject)
{
    // At the start of a branch it's the convention, so any case will do.
    // Elsewhere that would catch the likes of utf-8.
    static const QRegularExpression leading("^[A-Z][A-Z0-9]+-[0-9]+", QRegularExpression::CaseInsensitiveOption);
    static const QRegularExpression anywhere("\\b[A-Z][A-Z0-9]+-[0-9]+\\b");
    if (const auto match = leading.match(branch); match.hasMatch())
        return match.captured().toUpper();
    for (const QString &text : {branch, commitSubject}) {
        if (const auto match = anywhere.match(text); match.hasMatch())
            return match.captured();
    }
    return {};
}

// Tab-separated lines: G repo, branch, head; S the branch's own last commit;
// D files, insertions, deletions; U or R recent usage lines split by \x1f.
QByteArray Outcomes::captureScript(const QString &folder, const QString &agent, const QString &sessionId)
{
    QByteArray script = "cd " + quoted(folder).toUtf8() + " || exit 0\n" + gitPrelude + R"SH(
top=$(git rev-parse --show-toplevel 2>/dev/null) || exit 0
head=$(sha HEAD) || exit 0
printf 'G\t%s\t%s\t%s\n' "$top" "$(git rev-parse --abbrev-ref HEAD)" "$head"
b=$(base)
[ -n "$b" ] && printf 'S\t%s\n' "$(git log -1 --format=%s "$b..HEAD" | tr '\t' ' ')"
new=$(git ls-files --others --exclude-standard "$top" | wc -l)
git diff --numstat HEAD | awk -v n="$new" '{ f++; i += $1; d += $2 } END { printf "D\t%d\t%d\t%d\n", f + n, i, d }'
)SH";
    if (!SessionLaunch::isSessionId(sessionId))
        return script;
    const QByteArray id = sessionId.toLatin1();
    if (agent == "claude")
        script += "for t in \"$HOME\"/.claude/projects/*/" + id + R"SH(.jsonl; do
  [ -f "$t" ] && { printf 'U\t'; tail -c 400000 "$t" | grep '"usage"' | grep -v '"isSidechain":true' | tail -n 3 | tr '\n' '\037'; echo; }
done
)SH";
    else if (agent == "codex")
        script += "t=$(find \"$HOME/.codex/sessions\" -name '*-" + id + R"SH(.jsonl' 2>/dev/null | head -n 1)
[ -n "$t" ] && { printf 'R\t'; tail -c 400000 "$t" | grep -E '"(token_count|turn_context)"' | tail -n 12 | tr '\n' '\037'; echo; }
)SH";
    return script + "exit 0\n";
}

std::optional<Outcomes::Capture> Outcomes::parseCapture(const QByteArray &output)
{
    Capture capture;
    Handoff &h = capture.handoff;
    QString subject;
    AgentSession usage;
    for (const QByteArray &line : output.split('\n')) {
        const QList<QByteArray> fields = line.split('\t');
        if (fields[0] == "G" && fields.size() == 4) {
            h.repo = QString::fromUtf8(fields[1]);
            h.branch = QString::fromUtf8(fields[2]);
            h.head = QString::fromLatin1(fields[3]).trimmed();
        } else if (fields[0] == "S") {
            subject = QString::fromUtf8(line.mid(2));
        } else if (fields[0] == "D" && fields.size() == 4) {
            h.files = fields[1].toInt();
            h.insertions = fields[2].toInt();
            h.deletions = fields[3].trimmed().toInt();
        } else if (fields[0] == "U") {
            AgentSessions::applyTranscript(usage, line.mid(2).replace('\x1f', '\n'));
        } else if (fields[0] == "R") {
            AgentSessions::applyRollout(usage, line.mid(2).replace('\x1f', '\n'));
        }
    }
    if (h.repo.isEmpty())
        return std::nullopt;
    h.ticket = ticketFor(h.branch, subject);
    h.model = usage.model;
    capture.reading = usage.contextTokens;
    return capture;
}

// For each branch B, its number and what git knows: does it exist, is it on
// its remote, in the base, ahead of it. For each repo R, its GitHub address.
QByteArray Outcomes::statusScript(const QList<Handoff> &newestPerBranch)
{
    QByteArray script = QByteArray(gitPrelude) + R"SH(
# Not "in": dash, which is sh on Debian and Ubuntu, keeps that for itself.
within() { [ -n "$1" ] && [ -n "$2" ] && git merge-base --is-ancestor "$1" "$2" 2>/dev/null; }
repo() {
  ok=; cd "$1" 2>/dev/null && git rev-parse --git-dir >/dev/null 2>&1 || return
  ok=1; b=$(base); printf 'R\t%s\t%s\n' "$2" "$(git remote get-url origin 2>/dev/null)"
}
branch() {
  [ -n "$ok" ] || return
  if [ "$2" = HEAD ]; then t=$(sha HEAD); else t=$(sha "refs/heads/$2"); fi
  r=$(sha "refs/remotes/origin/$2")
  f=
  [ -n "$t" ] && f=$f"e"
  [ -n "$r" ] && f=$f"r"
  within "$t" "$r" && f=$f"p"
  [ "$t" = "$b" ] || { within "$t" "$b" && f=$f"m"; within "$b" "$t" && f=$f"a"; }
  [ -n "$t" ] || { within "$3" "$b" && f=$f"m"; }
  [ "$t" = "$3" ] && f=$f"h"
  printf 'B\t%s\t%s\n' "$1" "$f"
}
)SH";
    QString repo;
    bool first = true;
    for (qsizetype i = 0; i < newestPerBranch.size(); ++i) {
        const Handoff &h = newestPerBranch[i];
        if (first || h.repo != repo)
            script += "repo " + quoted(h.repo).toUtf8() + ' ' + QByteArray::number(i) + '\n';
        first = false;
        repo = h.repo;
        script += "branch " + QByteArray::number(i) + ' ' + quoted(h.branch).toUtf8() + ' ' + quoted(h.head).toUtf8() + '\n';
    }
    return script + "exit 0\n";
}

Outcomes::Report Outcomes::parseStatus(const QByteArray &output, const QList<Handoff> &asked)
{
    Report report;
    for (const QByteArray &line : output.split('\n')) {
        const QList<QByteArray> fields = line.trimmed().split('\t');
        const qsizetype index = fields.value(1).toLongLong();
        if (fields.size() < 2 || index >= asked.size())
            continue;
        const Handoff &h = asked[index];
        if (fields[0] == "R") {
            static const QRegularExpression github("github\\.com[:/]+([^/\\s]+/[^/\\s]+?)(\\.git)?/?$");
            if (const auto match = github.match(QString::fromUtf8(fields.value(2))); match.hasMatch())
                report.remotes.insert(h.distro + u'\n' + h.repo, match.captured(1));
        } else if (fields[0] == "B") {
            const QByteArray flags = fields.value(2);
            const Status pending = h.files > 0 && flags.contains('h') ? Status::NeedsReview : Status::Clean;
            Status status = pending;
            if (!flags.contains('e'))
                status = flags.contains('m') ? Status::Merged : Status::Clean;
            else if (h.branch == "main" || h.branch == "master")
                status = pending;
            else if (flags.contains('m'))
                status = Status::Merged;
            else if (flags.contains('r'))
                status = flags.contains('p') ? Status::Pushed : Status::Committed;
            else if (flags.contains('a'))
                status = Status::Committed;
            report.byBranch.insert(h.branchKey(), status);
        }
    }
    return report;
}

QByteArray Outcomes::pullRequestScript(const QString &slug, const QStringList &branches)
{
    // Names go in as variables, so nothing in one can change the query.
    QString declarations, fields;
    QJsonObject variables{{"owner", slug.section(u'/', 0, 0)}, {"repo", slug.section(u'/', 1, 1)}};
    for (qsizetype i = 0; i < branches.size(); ++i) {
        declarations += QString(",$b%1:String!").arg(i);
        fields += QString("b%1:pullRequests(headRefName:$b%1,first:1,orderBy:{field:CREATED_AT,direction:DESC})"
                          "{nodes{number url state isDraft commits(last:1){nodes{commit{statusCheckRollup{state}}}}}}").arg(i);
        variables.insert(QString("b%1").arg(i), branches[i]);
    }
    const QJsonObject body{{"query", "query($owner:String!,$repo:String!" + declarations
                                + "){repository(owner:$owner,name:$repo){" + fields + "}}"},
                           {"variables", variables}};
    return "PATH=\"$PATH:$HOME/.local/bin:/usr/local/bin:/home/linuxbrew/.linuxbrew/bin:/c/Program Files/GitHub CLI\"\n"
           "command -v gh >/dev/null || exit 0\n"
           "gh api graphql --hostname github.com --input - 2>/dev/null <<'STACKNUDGE'\n"
        + QJsonDocument(body).toJson(QJsonDocument::Compact) + "\nSTACKNUDGE\nexit 0\n";
}

QHash<QString, PullRequest> Outcomes::parsePullRequests(const QByteArray &output, const QStringList &branches)
{
    QHash<QString, PullRequest> found;
    const QJsonObject repo = QJsonDocument::fromJson(output).object()["data"].toObject()["repository"].toObject();
    for (qsizetype i = 0; i < branches.size(); ++i) {
        const QJsonObject node = repo[QString("b%1").arg(i)].toObject()["nodes"].toArray().first().toObject();
        PullRequest pull{node["number"].toInt(), node["url"].toString()};
        if (!pull.number || !pull.url.startsWith("https://github.com/"))
            continue;
        const QString state = node["state"].toString();
        pull.state = state == "MERGED" ? PullRequest::State::Merged
            : state == "CLOSED" ? PullRequest::State::Closed : PullRequest::State::Open;
        pull.draft = node["isDraft"].toBool();
        const QString checks = node["commits"].toObject()["nodes"].toArray().first().toObject()["commit"].toObject()
                                   ["statusCheckRollup"].toObject()["state"].toString();
        pull.checks = checks == "SUCCESS" ? PullRequest::Checks::Passing
            : checks == "FAILURE" || checks == "ERROR" ? PullRequest::Checks::Failing
            : checks == "PENDING" || checks == "EXPECTED" ? PullRequest::Checks::Pending : PullRequest::Checks::None;
        found.insert(branches[i], pull);
    }
    return found;
}

std::optional<Outcomes::Status> Outcomes::State::of(const QString &branchKey) const
{
    const auto pull = pulls.constFind(branchKey);
    if (pull != pulls.cend() && pull->state == PullRequest::State::Merged)
        return Status::Merged;
    if (pull != pulls.cend() && pull->state == PullRequest::State::Open)
        return Status::Pushed;
    const auto known = status.constFind(branchKey);
    return known == status.cend() ? std::nullopt : std::optional(*known);
}

bool Outcomes::Group::isShipped(const State &state) const
{
    return !branches.isEmpty() && std::all_of(branches.cbegin(), branches.cend(), [&state](const Branch &branch) {
        return state.of(branch.key) == Status::Merged;
    });
}

// Repo by repo, which is how the status script wants them.
QList<Handoff> Outcomes::newestPerBranch(const QList<Handoff> &newestFirst)
{
    QList<Handoff> newest;
    QSet<QString> seen;
    for (const Handoff &h : newestFirst) {
        if (!seen.contains(h.branchKey()))
            newest.append(h);
        seen.insert(h.branchKey());
    }
    std::stable_sort(newest.begin(), newest.end(), [](const Handoff &a, const Handoff &b) { return a.repo < b.repo; });
    return newest;
}

QList<Outcomes::Group> Outcomes::groups(const QList<Handoff> &newestFirst)
{
    QList<Group> groups;
    QHash<QString, qsizetype> byKey;
    for (const Handoff &h : newestFirst) {
        const QString ticket = h.ticket.isEmpty() ? ticketFor(h.branch) : h.ticket;
        const QString key = ticket.isEmpty() ? "r:" + h.distro + u'\n' + h.repo : "t:" + ticket;
        if (!byKey.contains(key)) {
            byKey.insert(key, groups.size());
            Group group;
            group.label = ticket.isEmpty() ? h.repoName() : ticket;
            group.isTicket = !ticket.isEmpty();
            group.updatedAt = h.updatedAt;
            groups.append(group);
        }
        Group &group = groups[byKey[key]];
        ++group.sessions;
        group.tokens += h.tokens;
        addOnce(group.repos, h.repoName());
        addOnce(group.agents, agentLabel(h.agent));
        auto branch = std::find_if(group.branches.begin(), group.branches.end(),
                                   [&h](const Branch &b) { return b.key == h.branchKey(); });
        if (branch == group.branches.end()) {
            // What's uncommitted is a fact about now, so only the newest counts.
            group.branches.append({h.branchKey(), h.branch, 0, 0, h.files, h.insertions, h.deletions});
            branch = group.branches.end() - 1;
        }
        ++branch->sessions;
        branch->tokens += h.tokens;
    }
    for (Group &group : groups) {
        std::stable_sort(group.branches.begin(), group.branches.end(),
                         [](const Branch &a, const Branch &b) { return a.tokens > b.tokens; });
    }
    std::stable_sort(groups.begin(), groups.end(), [](const Group &a, const Group &b) {
        return a.isTicket != b.isTicket ? a.isTicket : a.updatedAt > b.updatedAt;
    });
    return groups;
}

Outcomes::Summary Outcomes::summarize(const QList<Handoff> &newestFirst, const State &state, int days,
                                      const QDateTime &now)
{
    Summary summary;
    QList<Handoff> recent;
    QHash<QString, QDateTime> lastActivity;
    for (const Handoff &h : newestFirst) {
        if (h.updatedAt < now.addDays(-days))
            continue;
        recent.append(h);
        if (!lastActivity.contains(h.branchKey()))
            lastActivity.insert(h.branchKey(), h.updatedAt);
    }
    const auto add = [](QList<Share> &shares, const QString &label, qint64 tokens, bool shipped) {
        auto share = std::find_if(shares.begin(), shares.end(), [&label](const Share &s) { return s.label == label; });
        if (share == shares.end()) {
            shares.append({label});
            share = shares.end() - 1;
        }
        share->tokens += tokens;
        share->shipped += shipped ? tokens : 0;
    };
    for (const Handoff &h : recent) {
        const Bucket bucket = bucketFor(state.of(h.branchKey()), lastActivity[h.branchKey()], now);
        summary.tokens += h.tokens;
        summary.byBucket[int(bucket)] += h.tokens;
        add(summary.agents, agentLabel(h.agent), h.tokens, bucket == Bucket::Shipped);
        if (!h.model.isEmpty())
            add(summary.models, h.model, h.tokens, bucket == Bucket::Shipped);
    }
    summary.sessions = int(recent.size());
    for (const Group &group : groups(recent)) {
        summary.tickets += group.isTicket;
        // The furthest any of its branches got speaks for the group.
        Top top{group.label, {}, group.tokens, Bucket::InFlight, std::nullopt};
        QDateTime last;
        for (const Branch &branch : group.branches) {
            if (const auto status = state.of(branch.key); status && (!top.status || *status > *top.status))
                top.status = status;
            last = last.isValid() ? std::max(last, lastActivity[branch.key]) : lastActivity[branch.key];
            if (top.url.isEmpty())
                top.url = state.pulls.value(branch.key).url;
        }
        top.bucket = bucketFor(top.status, last, now);
        summary.top.append(top);
    }
    const auto byTokens = [](const auto &a, const auto &b) { return a.tokens > b.tokens; };
    std::stable_sort(summary.top.begin(), summary.top.end(), byTokens);
    std::stable_sort(summary.agents.begin(), summary.agents.end(), byTokens);
    std::stable_sort(summary.models.begin(), summary.models.end(), byTokens);
    summary.top = summary.top.mid(0, topCount);
    return summary;
}
