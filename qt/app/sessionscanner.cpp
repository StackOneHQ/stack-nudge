#include "sessionscanner.h"

#include "processchain.h"
#include "wsl.h"

#include <QDir>
#include <QFile>

#include <windows.h>

#include <memory>

namespace {

QByteArray tailOf(const QString &path, qint64 bytes)
{
    QFile file(path);
    if (!file.open(QIODevice::ReadOnly))
        return {};
    file.seek(std::max<qint64>(0, file.size() - bytes));
    return file.readAll();
}

QList<AgentSession> windowsSessions()
{
    QList<AgentSession> sessions;
    const QString home = QDir::homePath();
    for (const AgentProcess &process : processesNamed({"claude.exe", "codex.exe", "gemini.exe", "agy.exe", "node.exe", "bun.exe"})) {
        AgentSession session;
        session.agent = AgentSessions::detectAgent(process.arguments);
        if (session.agent.isEmpty())
            continue;
        const TerminalProcesses terminal = findTerminalProcesses(process.pid);
        session.pid = process.pid;
        session.terminalPid = terminal.terminal;
        session.tabPid = terminal.tab;
        session.path = process.folder;
        session.home = QDir::toNativeSeparators(home);
        QFile sidecar(QString("%1/.claude/sessions/%2.json").arg(home).arg(process.pid));
        if (session.agent == "claude" && sidecar.open(QIODevice::ReadOnly)) {
            if (!AgentSessions::applySidecar(session, sidecar.readAll()))
                continue;
            const QDir projects(home + "/.claude/projects");
            for (const QString &project : projects.entryList(QDir::Dirs | QDir::NoDotAndDotDot)) {
                const QString transcript = projects.filePath(project) + u'/' + session.sessionId + ".jsonl";
                if (!session.sessionId.isEmpty() && QFile::exists(transcript))
                    AgentSessions::applyTranscript(session, tailOf(transcript, 400'000));
            }
        } else if (!terminal.terminal) {
            // Nothing says it's a session: part of a desktop app, or a script.
            continue;
        }
        sessions.append(session);
    }
    return sessions;
}

}

void SessionScanner::scan()
{
    if (std::exchange(m_scanning, true))
        return;
    Wsl::runningDistros(this, [this](const QStringList &distros) {
        struct Scan { QList<AgentSession> sessions; qsizetype waiting; };
        const auto scan = std::make_shared<Scan>(Scan{windowsSessions(), distros.size()});
        const auto finish = [this, scan] {
            m_scanning = false;
            emit scanned(scan->sessions);
        };
        if (distros.isEmpty())
            finish();
        for (const QString &distro : distros) {
            Wsl::run(distro, AgentSessions::scanScript(), 5000, this, [scan, finish, distro](const QByteArray &output) {
                scan->sessions += AgentSessions::parseScan(output, distro);
                if (--scan->waiting == 0)
                    finish();
            });
        }
    });
}

void SessionScanner::stop(const AgentSession &session)
{
    if (!session.distro.isEmpty()) {
        Wsl::run(session.distro, "kill -TERM " + QByteArray::number(session.pid) + '\n', 5000, this,
                 [](const QByteArray &) {});
        return;
    }
    if (const HANDLE process = OpenProcess(PROCESS_TERMINATE, FALSE, DWORD(session.pid))) {
        TerminateProcess(process, 1);
        CloseHandle(process);
    }
}
