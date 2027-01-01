#pragma once

#include <QByteArray>
#include <QString>

// Our entries in an agent's hooks file. Port of the parts of
// panel/HookManifest.swift the Windows app needs; the hooks are the ones
// hook-manifest.json lists for Claude Code and Codex.
namespace HookSetup {

enum class State {
    Missing,    // none of ours
    Outdated,   // ours, but for another copy of StackNudge, or incomplete
    Connected,
    Unreadable, // not a file we can change safely
};

// `program` is the hook program as the agent's shell should run it. `agent` is
// claude-code or codex.
State state(const QByteArray &file, const QString &agent, const QString &program);

// The file with our hooks added or removed, and everything else in it kept.
// Empty when the file is Unreadable.
QByteArray connected(const QByteArray &file, const QString &agent, const QString &program);
QByteArray disconnected(const QByteArray &file, const QString &agent);

// The program for a shell, with what WSL needs in front of it.
QString windowsProgram(const QString &exe);
QString wslProgram(const QString &exe);

}
