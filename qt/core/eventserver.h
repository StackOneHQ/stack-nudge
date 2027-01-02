#pragma once

#include "nudgeevent.h"

#include <QHash>
#include <QLocalServer>

class QLocalSocket;

// Listens for hooks. A hook writes one JSON line; one that can take an answer
// then keeps its connection open until it gets a reply line back. See
// qt/README.md for the protocol.
class EventServer : public QObject
{
    Q_OBJECT

public:
    // Allow and deny become the agent's decision. Release sends it back to its
    // own prompt.
    enum class Reply { Allow, Deny, Release };

    explicit EventServer(QObject *parent = nullptr);

    bool listen(const QString &name);
    void reply(const QUuid &event, Reply reply);

    // Per user, since Windows pipe names are machine-wide. STACKNUDGE_PIPE
    // overrides it, for tests.
    static QString pipeName();

signals:
    void received(const NudgeEvent &event);
    // The hook went away: answered in the agent's own prompt, or timed out.
    void hookGone(const QUuid &event);
    // A second launch asking this one to show itself.
    void showRequested();
    // The installer, or a copy taking this one's place.
    void quitRequested();

private:
    void accept();
    void readLine(QLocalSocket *socket);

    static constexpr qint64 maxLineBytes = 64 * 1024;

    QLocalServer m_server;
    QHash<QUuid, QLocalSocket *> m_waiting;
};
