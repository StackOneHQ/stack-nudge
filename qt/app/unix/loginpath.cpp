#include "loginpath.h"

#include <QProcess>
#include <QTimer>

#include <chrono>

using namespace std::chrono_literals;

void LoginPath::adopt(QObject *context, std::function<void()> done)
{
    auto *shell = new QProcess(context);
    shell->setStandardInputFile(QProcess::nullDevice());
    shell->setStandardErrorFile(QProcess::nullDevice());
    // Interactive, as that's where most people set it. In a session of its own,
    // or it would stop itself asking for the terminal we were started from.
    shell->setUnixProcessParameters(QProcess::UnixProcessFlag::CreateNewSession);
    QObject::connect(shell, &QProcess::finished, context, [shell, done](int, QProcess::ExitStatus status) {
        // After whatever else its startup files print.
        const QByteArray path = shell->readAllStandardOutput().split('\x1e').value(1);
        if (status == QProcess::NormalExit && !path.isEmpty())
            qputenv("PATH", path);
        shell->deleteLater();
        done();
    });
    QObject::connect(shell, &QProcess::errorOccurred, context, [shell, done](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart) {
            shell->deleteLater();
            done();
        }
    });
    QTimer::singleShot(5s, shell, &QProcess::kill);
    // printenv, since in fish $PATH is a list.
    shell->start(qEnvironmentVariable("SHELL", "/bin/sh"), {"-l", "-i", "-c", "printf '\\036'; printenv PATH | tr -d '\\n'; printf '\\036'"});
}
