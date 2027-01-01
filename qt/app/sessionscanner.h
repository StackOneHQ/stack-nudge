#pragma once

#include "agentsession.h"

#include <QObject>

// Looks for running agents, in Windows and in every running WSL distro.
class SessionScanner : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    void scan();
    // Ends the agent's process. WSL gets SIGTERM; Windows has no such request.
    void stop(const AgentSession &session);

signals:
    void scanned(const QList<AgentSession> &sessions);

private:
    bool m_scanning = false;
};
