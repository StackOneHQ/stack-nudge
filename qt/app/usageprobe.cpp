#include "usageprobe.h"

#include "wsl.h"

#include <QDir>
#include <QFile>
#include <QStandardPaths>
#include <QTimer>

#include <algorithm>
#include <memory>

namespace {

QString place(const QString &distro)
{
    return distro.isEmpty() ? QStringLiteral("Windows") : distro;
}

// Runs a tool installed in Windows. npm installs are .cmd files, which
// QProcess can start too.
void runTool(const QString &program, const QStringList &arguments, int timeoutMs, QObject *context,
             std::function<void(const QByteArray &)> done)
{
    auto *process = new QProcess(context);
    Wsl::hideConsole(*process);
    process->setWorkingDirectory(QDir::tempPath());
    process->setStandardInputFile(QProcess::nullDevice());
    const auto finish = [process, done = std::move(done), reported = std::make_shared<bool>(false)] {
        if (std::exchange(*reported, true))
            return;
        process->deleteLater();
        done(process->readAllStandardOutput());
    };
    QObject::connect(process, &QProcess::finished, process, finish);
    QObject::connect(process, &QProcess::errorOccurred, process, [finish](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            finish();
    });
    process->start(program, arguments);
    QTimer::singleShot(timeoutMs, process, &QProcess::kill);
}

}

QList<UsageReading> UsageProbe::readings() const
{
    return Usage::distinct(m_readings.values());
}

void UsageProbe::showSample(const QList<UsageReading> &readings)
{
    for (const UsageReading &reading : readings)
        m_readings.insert(reading.agent, reading);
    m_answered = true;
    emit updated();
}

void UsageProbe::refresh()
{
    if (isBusy())
        return;
    m_waiting = 1;
    emit updated();
    Wsl::runningDistros(this, [this](const QStringList &distros) {
        // A distro that has stopped keeps its last reading.
        const QStringList places = QStringList{QString()} + distros;
        m_waiting = int(places.size()) * 2;
        for (const QString &distro : places) {
            askClaude(distro);
            askCodex(distro);
        }
    });
}

void UsageProbe::finish(const QString &key, const UsageReading *reading)
{
    if (reading) {
        // Keep showing what was true a moment ago over an error.
        const UsageReading old = m_readings.value(key);
        const bool sameLogin = old.accountId == reading->accountId;
        if (!(reading->tiers.isEmpty() && !old.tiers.isEmpty() && sameLogin && reading->agent == "claude"))
            m_readings.insert(key, *reading);
    }
    if (--m_waiting == 0)
        m_answered = true;
    emit updated();
}

void UsageProbe::askClaude(const QString &distro)
{
    const QString key = "claude:" + distro;
    const QDateTime now = QDateTime::currentDateTime();
    if (m_retryAt.value(key) > now) {
        finish(key, nullptr);
        return;
    }
    const auto parse = [this, key, distro](const QByteArray &output) {
        if (!output.contains("\x1e" "found\n")) {
            finish(key, nullptr);
            return;
        }
        const QDateTime now = QDateTime::currentDateTime();
        UsageReading reading = Usage::parseClaude(output, now);
        reading.place = place(distro);
        if (reading.plan.isEmpty())
            reading.plan = m_plans.value(reading.accountId);
        else
            m_plans.insert(reading.accountId, reading.plan);
        if (reading.tiers.isEmpty() || reading.measuredAt != now) {
            const int minutes = std::min(15, 1 << std::min(4, m_refusals[key]++));
            m_retryAt.insert(key, now.addSecs(minutes * 60));
        } else {
            m_refusals.remove(key);
            m_retryAt.remove(key);
        }
        finish(key, &reading);
    };
    const bool withPlan = m_readings.value(key).plan.isEmpty();
    if (!distro.isEmpty()) {
        Wsl::run(distro, Usage::claudeScript(withPlan), 70'000, this, parse);
        return;
    }
    const QString tool = QStandardPaths::findExecutable("claude");
    if (tool.isEmpty()) {
        finish(key, nullptr);
        return;
    }
    // The same sections the WSL script prints.
    runTool(tool, {"auth", "status", "--json"}, 8000, this, [this, tool, parse](const QByteArray &auth) {
        runTool(tool, {"--print", "--strict-mcp-config", "--output-format", "json", "/usage"}, 25'000, this,
                [auth, parse](const QByteArray &usage) {
                    QFile config(QDir::homePath() + "/.claude.json");
                    const QByteArray settings = config.open(QIODevice::ReadOnly) ? config.readAll() : QByteArray();
                    parse("\x1e" "config\n" + settings + "\x1e" "found\nyes\n\x1e" "auth\n" + auth + "\x1e" "usage\n" + usage);
                });
    });
}

void UsageProbe::askCodex(const QString &distro)
{
    const QString key = "codex:" + distro;
    QProcess *process = nullptr;
    if (distro.isEmpty()) {
        const QString tool = QStandardPaths::findExecutable("codex");
        if (tool.isEmpty()) {
            finish(key, nullptr);
            return;
        }
        process = new QProcess(this);
        Wsl::hideConsole(*process);
        process->setProgram(tool);
        process->setArguments({"app-server"});
    } else {
        process = Wsl::command(distro, Usage::codexCommand(), this);
    }
    const auto output = std::make_shared<QByteArray>();
    const auto reported = std::make_shared<bool>(false);
    const auto stop = [this, key, distro, process, output, reported] {
        if (std::exchange(*reported, true))
            return;
        UsageReading reading;
        const bool answered = Usage::parseCodex(*output, QDateTime::currentDateTime(), reading);
        reading.place = place(distro);
        finish(key, answered ? &reading : nullptr);
        // It leaves by itself once its input closes.
        process->closeWriteChannel();
        QTimer::singleShot(3000, process, [process] {
            process->kill();
            process->deleteLater();
        });
    };
    connect(process, &QProcess::readyReadStandardOutput, this, [process, output, stop] {
        output->append(process->readAllStandardOutput());
        UsageReading ignored;
        if (Usage::parseCodex(*output, {}, ignored))
            stop();
    });
    connect(process, &QProcess::finished, this, stop);
    connect(process, &QProcess::errorOccurred, this, [stop](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            stop();
    });
    process->start();
    process->write(Usage::codexRequests());
    QTimer::singleShot(20'000, process, stop);
}
