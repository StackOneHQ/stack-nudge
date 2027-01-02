#include "logins.h"

#include <QDir>
#include <QFileInfo>

namespace {

// Large, and never where a login is.
const QStringList skipped{"AppData", "Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Library",
                          "node_modules", ".git", ".cache"};

bool has(const QString &folder, const char *file)
{
    return QFileInfo(folder + u'/' + QLatin1String(file)).isFile();
}

QStringList entries(const QString &setting)
{
    QStringList kept;
    for (const QString &entry : setting.split(u',', Qt::SkipEmptyParts))
        kept.append(entry.trimmed());
    return kept;
}

QByteArray quoted(const QString &text)
{
    return '\'' + text.toUtf8().replace("'", "'\\''") + '\'';
}

}

QList<Logins::Login> Logins::scan(const QString &home, const QString &claudeSetting, const QString &codexSetting)
{
    QList<Login> found;
    const auto add = [&found, &home](const QString &agent, const QString &folder) {
        const QString path = QFileInfo(folder).canonicalFilePath();
        // Home holds the default login's .claude.json.
        for (const QString &usual : {home, home + "/.claude", home + "/.codex"}) {
            if (path == QFileInfo(usual).canonicalFilePath())
                return;
        }
        if (!path.isEmpty() && !found.contains(Login{agent, path}))
            found.append({agent, path});
    };
    const auto listed = [&](const QString &agent, const QString &setting, const char *file) {
        for (const QString &entry : entries(setting)) {
            const bool inHome = entry.startsWith("~/") || entry.startsWith("~\\");
            // A path in a distro would be taken for one on this drive.
            if (!inHome && (entry.startsWith(u'/') || !QDir::isAbsolutePath(entry)))
                continue;
            const QString folder = inHome ? home + entry.mid(1) : entry;
            if (has(folder, file))
                add(agent, folder);
        }
    };
    listed("claude", claudeSetting, ".claude.json");
    listed("codex", codexSetting, "auth.json");

    QStringList level{home};
    for (int depth = 0; depth < 2; ++depth) {
        QStringList next;
        for (const QString &parent : std::as_const(level)) {
            const QStringList names = QDir(parent).entryList(QDir::Dirs | QDir::Hidden | QDir::NoDotAndDotDot, QDir::Name);
            for (const QString &name : names) {
                if (skipped.contains(name))
                    continue;
                const QString folder = parent + u'/' + name;
                if (has(folder, ".claude.json"))
                    add("claude", folder);
                // pi and others have an auth.json too. These two are Codex's.
                if (has(folder, "auth.json") && (has(folder, "installation_id") || has(folder, "version.json")))
                    add("codex", folder);
                next.append(folder);
            }
        }
        level = next;
    }
    return found;
}

QByteArray Logins::script(const QString &claudeSetting, const QString &codexSetting)
{
    QByteArray listed;
    for (const QString &folder : entries(claudeSetting))
        listed += "listed claude .claude.json " + quoted(folder) + '\n';
    for (const QString &folder : entries(codexSetting))
        listed += "listed codex auth.json " + quoted(folder) + '\n';
    return R"SH(
add() {
  at=$(readlink -f "$2") || return
  for usual in "$HOME" "$HOME/.claude" "$HOME/.codex"; do
    [ "$at" != "$(readlink -f "$usual")" ] || return
  done
  printf '%s\t%s\n' "$1" "$at"
}
listed() {
  case "$3" in "~/"*) set -- "$1" "$2" "$HOME/${3#??}" ;; /*) ;; *) return ;; esac
  [ ! -f "$3/$2" ] || add "$1" "$3"
}
)SH" + listed + R"SH(
for p in /proc/[0-9]*; do
  [ -O "$p" ] || continue
  a=$(tr '\0' ' ' < "$p/cmdline" 2>/dev/null) || continue
  case "$a" in *claude*) v=CLAUDE_CONFIG_DIR; w=claude; f=.claude.json ;; *codex*) v=CODEX_HOME; w=codex; f=auth.json ;; *) continue ;; esac
  at=$(tr '\0' '\n' < "$p/environ" 2>/dev/null | sed -n "s/^$v=//p" | head -n 1)
  [ -z "$at" ] || listed "$w" "$f" "$at"
done
for at in "$HOME"/* "$HOME"/.[!.]* "$HOME"/*/* "$HOME"/*/.[!.]* "$HOME"/.[!.]*/* "$HOME"/.[!.]*/.[!.]*; do
  case "$at" in */node_modules*|*/.git/*|*/.cache/*) continue ;; esac
  [ ! -f "$at/.claude.json" ] || add claude "$at"
  [ ! -f "$at/auth.json" ] || { [ ! -f "$at/installation_id" ] && [ ! -f "$at/version.json" ]; } || add codex "$at"
done
)SH";
}

QList<Logins::Login> Logins::parse(const QByteArray &output)
{
    QList<Login> found;
    for (const QByteArray &line : output.split('\n')) {
        const qsizetype tab = line.indexOf('\t');
        const Login login{QString::fromUtf8(line.left(tab)), QString::fromUtf8(line.mid(tab + 1))};
        if (tab > 0 && !found.contains(login))
            found.append(login);
    }
    return found;
}

QString Logins::label(const Login &login)
{
    const QString name = login.folder.section(u'/', -1);
    const QString usual = u'.' + login.agent;
    if (name == usual)
        return login.folder.section(u'/', -2, -2);
    return name.startsWith(usual + u'-') ? name.mid(usual.size() + 1) : name;
}
