#include "runningapp.h"

#include "eventserver.h"

#include <QLocalSocket>

#include <windows.h>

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
}
