// The command an agent's hook runs: stack-nudge-hook <agent> <stop|permission>.
// Sends the event to the app and, for a prompt the app can answer, waits and
// prints the decision. Silence on stdout always means "use your own prompt", so
// every failure here exits 0 having printed nothing.

#include "config.h"
#include "eventserver.h"
#include "hookpayload.h"
#include "processchain.h"

#include <QCoreApplication>
#include <QDir>
#include <QElapsedTimer>
#include <QFile>
#include <QJsonDocument>
#include <QLocalSocket>

#include <cstdio>

#ifdef Q_OS_WIN
#include <windows.h>
#else
#include <unistd.h>
#endif

namespace {

// Agents give a permission hook 600s; leave before we're killed.
constexpr int answerTimeoutMs = 550 * 1000;

QByteArray readStdin()
{
    // Run by hand, there's nobody to say it's done.
#ifdef Q_OS_WIN
    if (GetFileType(GetStdHandle(STD_INPUT_HANDLE)) == FILE_TYPE_CHAR)
        return {};
#else
    if (isatty(STDIN_FILENO))
        return {};
#endif
    QFile in;
    return in.open(stdin, QIODevice::ReadOnly) ? in.readAll() : QByteArray();
}

const char *decisionJson(const QByteArray &reply)
{
    if (reply == "allow")
        return R"({"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}})";
    if (reply == "deny")
        return R"({"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied via stack-nudge"}}})";
    return nullptr;
}

}

int main(int argc, char *argv[])
{
    QCoreApplication app(argc, argv);
    const QStringList args = app.arguments();
    if (args.size() < 3) {
        std::fputs("usage: stack-nudge-hook <agent> <stop|permission>\n", stderr);
        return 0;
    }
    const HookPayload payload(args[1], args[2], readStdin());
    if (qEnvironmentVariable("STACKNUDGE_HEADLESS_NUDGES") != QLatin1String("on")
        && HookPayload::isHeadless(args[1], qEnvironmentVariable("CLAUDE_CODE_ENTRYPOINT")))
        return 0;

    // The agent still asks in its own terminal.
    if (!payload.subagentLabel().isEmpty() && Config::load().text("STACKNUDGE_SUBAGENT_NUDGES") == "off")
        return 0;

    if (args[2] == QLatin1String("stop")) {
#ifdef Q_OS_WIN
        const QString distro = qEnvironmentVariable("WSL_DISTRO_NAME");
#else
        const QString distro;
#endif
        QFile transcript(HookPayload::windowsPath(payload.field(QStringLiteral("transcript_path")), distro));
        if (!transcript.fileName().isEmpty() && transcript.open(QIODevice::ReadOnly) && payload.backgroundSubagentPending(transcript.readAll()))
            return 0;
    }

    QJsonObject wire = payload.toWire(QDir::currentPath());
    // Linux's own hook, run in WSL, has Linux's own app to talk to.
#ifdef Q_OS_WIN
    if (const QString distro = qEnvironmentVariable("WSL_DISTRO_NAME"); !distro.isEmpty())
        wire.insert(QStringLiteral("wsl_distro"), distro);
#endif
    const TerminalProcesses terminal = findTerminalProcesses();
    if (terminal.terminal)
        wire.insert(QStringLiteral("terminal_pid"), qint64(terminal.terminal));
    if (terminal.tab)
        wire.insert(QStringLiteral("tab_pid"), qint64(terminal.tab));
    if (!terminal.tty.isEmpty())
        wire.insert(QStringLiteral("tty"), terminal.tty);
    if (!terminal.tmux.isEmpty())
        wire.insert(QStringLiteral("tmux"), terminal.tmux);

    QLocalSocket socket;
    socket.connectToServer(EventServer::pipeName());
    if (!socket.waitForConnected(500))
        return 0;
    socket.write(QJsonDocument(wire).toJson(QJsonDocument::Compact) + '\n');
    if (!socket.waitForBytesWritten(2000))
        return 0;

    if (!payload.isBlockable()) {
        // The app hangs up once it has read the line.
        if (socket.state() != QLocalSocket::UnconnectedState)
            socket.waitForDisconnected(2000);
        return 0;
    }

    QElapsedTimer waited;
    waited.start();
    while (!socket.canReadLine() && waited.elapsed() < answerTimeoutMs) {
        if (!socket.waitForReadyRead(int(answerTimeoutMs - waited.elapsed())))
            break;
    }
    if (const char *decision = decisionJson(socket.readLine().trimmed())) {
        std::puts(decision);
        std::fflush(stdout);
    }
    return 0;
}
