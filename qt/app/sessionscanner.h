#pragma once

#include "agentsession.h"

#include <QObject>

// Looks for running agents, on this computer and in every running WSL distro.
class SessionScanner : public QObject
{
    Q_OBJECT

public:
    using QObject::QObject;

    void scan();
    // Asks the agent to end, except in Windows itself, which can only end it.
    void stop(const AgentSession &session);

signals:
    void scanned(const QList<AgentSession> &sessions);

private:
    bool m_scanning = false;
};
