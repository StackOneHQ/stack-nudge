#include "runningapp.h"

#include "eventserver.h"

#include <QLocalSocket>

#ifdef Q_OS_WIN
#include <windows.h>
#else
#include <QDeadlineTimer>
#include <QThread>
#endif

namespace {

bool send(QLocalSocket &socket, const char *line)
{
    socket.write(line);
    socket.waitForBytesWritten(1000);
    return socket.state() == QLocalSocket::UnconnectedState || socket.waitForDisconnected(1000);
}

}

bool RunningApp::show()
{
    QLocalSocket socket;
    socket.connectToServer(EventServer::pipeName());
    if (!socket.waitForConnected(300))
        return false;
    send(socket, "show\n");
    return true;
}

bool RunningApp::quit()
{
    QLocalSocket socket;
    socket.connectToServer(EventServer::pipeName());
    if (!socket.waitForConnected(300))
        return true;
#ifdef Q_OS_WIN
    // Its files stay in use until the process ends, a little after its pipe.
    ULONG pid = 0;
    HANDLE process = nullptr;
    if (GetNamedPipeServerProcessId(reinterpret_cast<HANDLE>(socket.socketDescriptor()), &pid))
        process = OpenProcess(SYNCHRONIZE, FALSE, pid);
    send(socket, "quit\n");
    if (!process)
        return false;
    const bool gone = WaitForSingleObject(process, 5000) == WAIT_OBJECT_0;
    CloseHandle(process);
    return gone;
#else
    send(socket, "quit\n");
    for (const QDeadlineTimer deadline(5000); !deadline.hasExpired(); QThread::msleep(50)) {
        QLocalSocket again;
        again.connectToServer(EventServer::pipeName());
        if (!again.waitForConnected(300))
            return true;
    }
    return false;
#endif
}
