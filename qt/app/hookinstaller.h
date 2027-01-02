#pragma once

#include "hooksetup.h"

#include <QMap>
#include <QObject>

#include <functional>

// Connects the agents found on this computer and in running WSL distros, by adding
// our hooks to their settings. Nothing is changed until it's asked to.
class HookInstaller : public QObject
{
    Q_OBJECT

public:
    struct Target
    {
        QString agent;      // as HookSetup has it
        QString distro;     // empty for this computer
        QString label;      // "Claude Code · Ubuntu"
        HookSetup::State state = HookSetup::State::Missing;
    };

    using QObject::QObject;

    void refresh();
    const QMap<QString, Target> &targets() const { return m_targets; }
    bool isAnyConnected() const;
    // Still reading settings files.
    bool isLooking() const { return m_looking > 0; }
    // Takes our hooks out everywhere they can be reached, then calls `done`.
    void disconnectAll(std::function<void()> done);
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
    int m_looking = 0;
};
