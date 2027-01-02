#include "eventserver.h"

#include "config.h"

#include <QDir>
#include <QFileInfo>
#include <QLocalSocket>

EventServer::EventServer(QObject *parent) : QObject(parent)
{
    m_server.setSocketOptions(QLocalServer::UserAccessOption);
    connect(&m_server, &QLocalServer::newConnection, this, &EventServer::accept);
}

QString EventServer::pipeName()
{
    const QString override = qEnvironmentVariable("STACKNUDGE_PIPE");
    if (!override.isEmpty())
        return override;
#ifdef Q_OS_WIN
    return QStringLiteral("stack-nudge-panel-") + qEnvironmentVariable("USERNAME");
#else
    // A bare name would go in $TMPDIR, which some agents change for their hooks.
    return stackNudgeDir() + "/panel-qt.sock";
#endif
}

bool EventServer::listen(const QString &name)
{
    if (QDir::isAbsolutePath(name))
        QDir().mkpath(QFileInfo(name).path());
    if (m_server.listen(name))
        return true;
    // A socket outlives an app that crashed. One that answers is in use.
    QLocalSocket other;
    other.connectToServer(name);
    return !other.waitForConnected(300) && QLocalServer::removeServer(name) && m_server.listen(name);
}

void EventServer::accept()
{
    while (QLocalSocket *socket = m_server.nextPendingConnection()) {
        connect(socket, &QLocalSocket::disconnected, socket, &QObject::deleteLater);
        connect(socket, &QLocalSocket::readyRead, this, [this, socket] { readLine(socket); });
        readLine(socket);
    }
}

void EventServer::readLine(QLocalSocket *socket)
{
    if (!socket->canReadLine()) {
        if (socket->bytesAvailable() > maxLineBytes)
            socket->abort();
        return;
    }
    const QByteArray line = socket->readLine();
    // One line per connection; anything after it is ignored.
    disconnect(socket, &QLocalSocket::readyRead, this, nullptr);

    if (line.trimmed() == "show") {
        socket->disconnectFromServer();
        emit showRequested();
        return;
    }
    if (line.trimmed() == "quit") {
        socket->disconnectFromServer();
        emit quitRequested();
        return;
    }
    const auto event = line.size() > maxLineBytes ? std::nullopt : NudgeEvent::parse(line);
    if (!event) {
        socket->abort();
        return;
    }
    if (!event->isBlocking) {
        socket->disconnectFromServer();
        emit received(*event);
        return;
    }
    const QUuid id = event->id;
    m_waiting.insert(id, socket);
    emit received(*event);
    connect(socket, &QLocalSocket::disconnected, this, [this, id] {
        if (m_waiting.remove(id))
            emit hookGone(id);
    });
    // It may have gone before we were listening for that.
    if (socket->state() == QLocalSocket::UnconnectedState && m_waiting.remove(id))
        emit hookGone(id);
}

void EventServer::reply(const QUuid &event, Reply reply)
{
    QLocalSocket *socket = m_waiting.take(event);
    if (!socket)
        return;
    socket->write(reply == Reply::Allow ? "allow\n" : reply == Reply::Deny ? "deny\n" : "release\n");
    socket->flush();
    socket->disconnectFromServer();
}
