#pragma once

#include <QByteArray>
#include <QString>

// Our entries in an agent's hooks file. Port of the parts of
// panel/HookManifest.swift this app needs; the hooks are the ones
// hook-manifest.json lists, and pi's extension.
namespace HookSetup {

enum class State {
    Missing,    // none of ours
    Outdated,   // ours, but for another copy of StackNudge, or incomplete
    Connected,
    Unreadable, // not a file we can change safely
};

// `program` is the hook program as the agent's shell should run it. `agent` is
// claude-code, codex, cursor, gemini, antigravity or pi.
State state(const QByteArray &file, const QString &agent, const QString &program);

// The file with our hooks added or removed, and everything else in it kept.
// Empty when the file is Unreadable.
QByteArray connected(const QByteArray &file, const QString &agent, const QString &program);
QByteArray disconnected(const QByteArray &file, const QString &agent);

// pi has no hooks to add to. It loads any extension it finds, so the file is
// all ours, and disconnecting removes it.
bool isWholeFile(const QString &agent);

// The program for a shell on this computer, and for one in WSL, with what that
// needs in front of it.
QString localProgram(const QString &exe);
QString wslProgram(const QString &exe);

}
