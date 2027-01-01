#pragma once

#include "hooksetup.h"

#include <QMap>
#include <QObject>

// Connects Claude Code and Codex, in Windows and in running WSL distros, by
// adding our hooks to their settings. Nothing is changed until it's asked to.
class HookInstaller : public QObject
{
    Q_OBJECT

public:
    struct Target
    {
        QString agent;      // claude-code or codex
        QString distro;     // empty for Windows
        QString label;      // "Claude Code · Ubuntu"
        HookSetup::State state = HookSetup::State::Missing;
    };

    using QObject::QObject;

    void refresh();
    const QMap<QString, Target> &targets() const { return m_targets; }
    bool isAnyConnected() const;
    // Connects the target, or disconnects one that's connected.
    void toggle(const QString &id);

signals:
    void updated();
    void failed(const QString &message);

private:
    using Files = QMap<QString, QByteArray>;    // by agent; only installed agents
    void read(const QString &distro, std::function<void(const Files &, const QString &program)> done);
    void write(const Target &target, const QByteArray &contents);

    QMap<QString, Target> m_targets;
};
