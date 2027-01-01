#include "wsl.h"

#include <QPointer>
#include <QTimer>

#include <windows.h>

#include <memory>

namespace {

// STACKNUDGE_WSL_HOME points scripts at another home folder, for tests.
QByteArray homeOverride()
{
    const QByteArray home = qgetenv("STACKNUDGE_WSL_HOME");
    return home.isEmpty() ? QByteArray() : "HOME='" + home + "'; export HOME\n";
}

void collect(QProcess *process, const QByteArray &input, int timeoutMs, std::function<void(const QByteArray &)> done)
{
    auto *timeout = new QTimer(process);
    timeout->setSingleShot(true);
    QObject::connect(timeout, &QTimer::timeout, process, &QProcess::kill);
    const auto finish = [process, done = std::move(done), reported = std::make_shared<bool>(false)](bool ok) {
        if (std::exchange(*reported, true))
            return;
        process->deleteLater();
        done(ok ? process->readAllStandardOutput() : QByteArray());
    };
    QObject::connect(process, &QProcess::finished, process,
                     [finish](int, QProcess::ExitStatus status) { finish(status == QProcess::NormalExit); });
    QObject::connect(process, &QProcess::errorOccurred, process, [finish](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            finish(false);
    });
    process->start();
    process->write(input);
    process->closeWriteChannel();
    timeout->start(timeoutMs);
}

}

void Wsl::hideConsole(QProcess &process)
{
    process.setCreateProcessArgumentsModifier(
        [](QProcess::CreateProcessArguments *arguments) { arguments->flags |= CREATE_NO_WINDOW; });
    process.setStandardErrorFile(QProcess::nullDevice());
}

void Wsl::runningDistros(QObject *context, std::function<void(const QStringList &)> done)
{
    auto *process = new QProcess(context);
    hideConsole(*process);
    process->setProgram("wsl.exe");
    process->setArguments({"--list", "--running", "--quiet"});
    collect(process, {}, 5000, [done = std::move(done)](const QByteArray &output) {
        // wsl.exe's own output is UTF-16.
        const QString text = QString::fromUtf16(reinterpret_cast<const char16_t *>(output.constData()), output.size() / 2);
        QStringList distros;
        for (const QString &line : text.split(u'\n', Qt::SkipEmptyParts)) {
            const QString name = line.trimmed();
            // With none running it prints a sentence instead.
            if (!name.isEmpty() && !name.contains(u' ') && !name.startsWith("docker-desktop"))
                distros.append(name);
        }
        done(distros);
    });
}

void Wsl::run(const QString &distro, const QByteArray &script, int timeoutMs, QObject *context,
              std::function<void(const QByteArray &)> done)
{
    auto *process = new QProcess(context);
    hideConsole(*process);
    process->setProgram("wsl.exe");
    process->setArguments({"-d", distro, "--exec", "sh", "-s"});
    collect(process, homeOverride() + script, timeoutMs, std::move(done));
}

QProcess *Wsl::command(const QString &distro, const QString &script, QObject *parent)
{
    auto *process = new QProcess(parent);
    hideConsole(*process);
    process->setProgram("wsl.exe");
    process->setArguments({"-d", distro, "--exec", "sh", "-c", QString::fromUtf8(homeOverride()) + script});
    return process;
}
