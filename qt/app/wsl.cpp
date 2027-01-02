#include "wsl.h"

#include <QDir>
#include <QFileInfo>
#include <QPointer>
#include <QStandardPaths>
#include <QTimer>

#include <memory>
#include <utility>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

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
#ifdef Q_OS_WIN
    process.setCreateProcessArgumentsModifier(
        [](QProcess::CreateProcessArguments *arguments) { arguments->flags |= CREATE_NO_WINDOW; });
#endif
    process.setStandardErrorFile(QProcess::nullDevice());
}

#ifdef Q_OS_WIN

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

void Wsl::shell(const QString &distro, const QByteArray &script, int timeoutMs, QObject *context,
                std::function<void(const QByteArray &)> done)
{
    if (!distro.isEmpty()) {
        run(distro, script, timeoutMs, context, std::move(done));
        return;
    }
    QStringList folders;
    // …\\Git\\cmd\\git.exe or …\\Git\\bin\\git.exe, beside …\\Git\\bin\\sh.exe.
    if (const QString git = QStandardPaths::findExecutable("git"); !git.isEmpty())
        folders.append(QFileInfo(git).dir().filePath("../bin"));
    folders.append(qEnvironmentVariable("ProgramFiles") + "/Git/bin");
    folders.append(qEnvironmentVariable("LOCALAPPDATA") + "/Programs/Git/bin");
    for (const QString &folder : folders) {
        if (!QFileInfo::exists(folder + "/sh.exe"))
            continue;
        auto *process = new QProcess(context);
        hideConsole(*process);
        process->setProgram(QDir::cleanPath(folder + "/sh.exe"));
        process->setArguments({"-s"});
        collect(process, script, timeoutMs, std::move(done));
        return;
    }
    done({});
}

QProcess *Wsl::command(const QString &distro, const QString &script, QObject *parent)
{
    auto *process = new QProcess(parent);
    hideConsole(*process);
    process->setProgram("wsl.exe");
    process->setArguments({"-d", distro, "--exec", "sh", "-c", QString::fromUtf8(homeOverride()) + script});
    return process;
}

#else

void Wsl::runningDistros(QObject *context, std::function<void(const QStringList &)> done)
{
    // Later, as it is in Windows.
    QTimer::singleShot(0, context, [done = std::move(done)] { done({}); });
}

void Wsl::run(const QString &distro, const QByteArray &script, int timeoutMs, QObject *context,
              std::function<void(const QByteArray &)> done)
{
    shell(distro, script, timeoutMs, context, std::move(done));
}

void Wsl::shell(const QString &, const QByteArray &script, int timeoutMs, QObject *context,
                std::function<void(const QByteArray &)> done)
{
    auto *process = new QProcess(context);
    hideConsole(*process);
    process->setProgram("/bin/sh");
    process->setArguments({"-s"});
    collect(process, homeOverride() + script, timeoutMs, std::move(done));
}

QProcess *Wsl::command(const QString &, const QString &script, QObject *parent)
{
    auto *process = new QProcess(parent);
    hideConsole(*process);
    process->setProgram("/bin/sh");
    process->setArguments({"-c", QString::fromUtf8(homeOverride()) + script});
    return process;
}

#endif
