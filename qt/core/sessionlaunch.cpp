#include "sessionlaunch.h"

#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QRegularExpression>

#include <algorithm>

namespace {

constexpr int titleLength = 70;

QList<QJsonObject> objects(const QByteArray &text)
{
    QList<QJsonObject> found;
    for (const QByteArray &line : text.split('\n')) {
        // Lines cut by the edge of a chunk don't parse.
        const QJsonObject object = QJsonDocument::fromJson(line).object();
        if (!object.isEmpty())
            found.append(object);
    }
    return found;
}

QString titleIn(const QJsonObject &record)
{
    const QString type = record["type"].toString();
    return (type == "summary" ? record["summary"] : type == "custom-title" ? record["customTitle"]
            : type == "ai-title" ? record["aiTitle"] : QJsonValue()).toString().simplified();
}

QString promptIn(const QJsonObject &record)
{
    if (record["type"].toString() != "user" || record["isMeta"].toBool())
        return {};
    const QJsonValue content = record["message"].toObject()["content"];
    QString text = content.toString();
    for (const QJsonValue &part : content.toArray()) {
        if (text.isEmpty() && part["type"].toString() == "text")
            text = part["text"].toString();
    }
    text = text.simplified();
    // Command wrappers and reminders aren't something you typed.
    return text.startsWith(u'<') ? QString() : text;
}

}

bool SessionLaunch::isSessionId(const QString &id)
{
    static const QRegularExpression uuid("^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$");
    return uuid.match(id).hasMatch();
}

RecentSession SessionLaunch::parseTranscript(const QString &id, const QByteArray &head, const QByteArray &tail,
                                             const QDateTime &modified)
{
    RecentSession session{id, {}, {}, {}, modified};
    const QList<QJsonObject> first = objects(head);
    const QList<QJsonObject> last = objects(tail);
    for (const QJsonObject &record : first + last) {
        // A script's run, not one of yours.
        if (record["entrypoint"].toString().startsWith("sdk-"))
            return {id, {}, {}, {}, modified};
        if (session.folder.isEmpty())
            session.folder = record["cwd"].toString();
    }
    // Titles are rewritten as a session goes on.
    const QList<QJsonObject> all = first + last;
    for (auto record = all.crbegin(); record != all.crend() && session.title.isEmpty(); ++record)
        session.title = titleIn(*record);
    for (auto record = first.cbegin(); record != first.cend() && session.title.isEmpty(); ++record)
        session.title = promptIn(*record);
    if (session.title.isEmpty())
        session.title = id;
    if (session.title.size() > titleLength)
        session.title = session.title.left(titleLength - 1).trimmed() + QStringLiteral("\u2026");
    return session;
}

// F, modified, id; then H and T, the useful lines of each end split by \x1f;
// then D if its folder is still there.
QByteArray SessionLaunch::recentScript()
{
    return R"SH(
cd "$HOME/.claude/projects" 2>/dev/null || exit 0
export LC_ALL=C
ls -t ./*/*.jsonl 2>/dev/null | grep -E '/[0-9a-fA-F-]{36}\.jsonl$' | head -n 40 | while IFS= read -r f; do
  id=${f##*/}; id=${id%.jsonl}
  head=$(head -c 131072 "$f" | grep -E '"type":"(user|summary|custom-title|ai-title)"' | head -n 6)
  dir=$(printf '%s\n' "$head" | sed -n 's/.*"cwd":"\([^"]*\)".*/\1/p' | head -n 1)
  [ -n "$dir" ] && [ -d "$dir" ] || continue
  printf 'F\t%s\t%s\n' "$(stat -c %Y "$f")" "$id"
  printf 'H\t'; printf '%s\n' "$head" | tr '\n' '\037'; echo
  printf 'T\t'; tail -c 131072 "$f" | grep -E '"type":"(summary|custom-title|ai-title)"' | tail -n 2 | tr '\n' '\037'; echo
done
)SH";
}

QList<RecentSession> SessionLaunch::parseRecent(const QByteArray &output, const QString &distro)
{
    QList<RecentSession> sessions;
    QString id;
    QDateTime modified;
    QByteArray head;
    for (const QByteArray &line : output.split('\n')) {
        const QByteArray rest = line.mid(2);
        if (line.startsWith("F\t")) {
            modified = QDateTime::fromSecsSinceEpoch(rest.split('\t').value(0).toLongLong());
            id = QString::fromLatin1(rest.split('\t').value(1));
        } else if (line.startsWith("H\t")) {
            head = QByteArray(rest).replace('\x1f', '\n');
        } else if (line.startsWith("T\t") && isSessionId(id)) {
            RecentSession session = parseTranscript(id, head, QByteArray(rest).replace('\x1f', '\n'), modified);
            session.distro = distro;
            if (!session.folder.isEmpty())
                sessions.append(session);
            id.clear();
        }
    }
    return sessions;
}

QByteArray SessionLaunch::reposScript(const QString &root)
{
    QString quoted = root;
    quoted.replace(u'\'', "'\\''");
    return "root='" + quoted.toUtf8() + R"SH('
case "$root" in '~') root=$HOME ;; '~/'*) root=$HOME/${root#'~/'} ;; esac
for d in "$root"/*/; do [ -e "$d.git" ] && printf '%s\n' "${d%/}"; done
exit 0
)SH";
}

bool SessionLaunch::isWindowsPath(const QString &path)
{
    return path.startsWith("\\\\") || (path.size() > 1 && path[1] == u':');
}

QList<RecentSession> SessionLaunch::offer(QList<RecentSession> sessions, const QStringList &running, int limit)
{
    sessions.removeIf([&running](const RecentSession &session) { return running.contains(session.id); });
    std::stable_sort(sessions.begin(), sessions.end(),
                     [](const RecentSession &a, const RecentSession &b) { return a.at > b.at; });
    return sessions.mid(0, limit);
}

QStringList SessionLaunch::terminalArguments(const QString &distro, const QString &folder, const QString &sessionId)
{
    // Windows Terminal splits its command line at semicolons, even quoted ones.
    QString escaped = folder;
    escaped.replace(u';', "\\;");
    const QString claude = sessionId.isEmpty() ? QStringLiteral("claude") : "claude --resume " + sessionId;
    if (distro.isEmpty())
        return {"-w", "new", "-d", escaped, "cmd.exe", "/k", claude};
    // Through your own login shell, which is what puts claude on the PATH.
    return {"-w", "new", "wsl.exe", "-d", distro, "--cd", escaped, "--exec", "sh", "-c",
            QString("exec $SHELL -lic '%1 && exec $SHELL || exec $SHELL'").arg(claude)};
}
