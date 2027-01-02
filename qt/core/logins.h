#pragma once

#include <QByteArray>
#include <QList>
#include <QString>

// Claude Code and Codex keep one login per folder, named by CLAUDE_CONFIG_DIR
// and CODEX_HOME, so a second account is a second folder. These are the ones
// besides ~/.claude and ~/.codex: found up to two levels under home, in what's
// running, or listed in STACKNUDGE_CLAUDE_CONFIG_DIRS and STACKNUDGE_CODEX_HOMES.
namespace Logins {

struct Login
{
    QString agent;      // claude or codex
    QString folder;
    bool operator==(const Login &) const = default;
};

// For Windows, which doesn't say what a running program's variables are.
QList<Login> scan(const QString &home, const QString &claudeSetting, const QString &codexSetting);

// The same for a distro, as a script and what it printed. An auth.json is only
// checked for, never read.
QByteArray script(const QString &claudeSetting, const QString &codexSetting);
QList<Login> parse(const QByteArray &output);

// "work" for ~/.claude-work, ~/.codex-work and ~/work/.codex.
QString label(const Login &login);

}
