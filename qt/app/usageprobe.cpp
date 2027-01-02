#include "usageprobe.h"

#include "platform.h"
#include "wsl.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QLocale>
#include <QPointer>
#include <QStandardPaths>
#include <QThreadPool>
#include <QTimer>

#include <algorithm>
#include <memory>

namespace {

QString place(const QString &distro)
{
    return distro.isEmpty() ? Platform::thisComputer() : distro;
}

QProcessEnvironment environmentFor(const QString &name, const QString &folder)
{
    auto environment = QProcessEnvironment::systemEnvironment();
    if (!folder.isEmpty())
        environment.insert(name, QDir::toNativeSeparators(folder));
    return environment;
}

// Runs a tool on this computer. In Windows npm installs are .cmd files, which
// QProcess can start too.
void runTool(const QString &program, const QStringList &arguments, const QProcessEnvironment &environment, int timeoutMs, QObject *context,
             std::function<void(const QByteArray &)> done, QProcess::ProcessChannelMode channels = QProcess::SeparateChannels)
{
    auto *process = new QProcess(context);
    Wsl::hideConsole(*process);
    process->setProcessEnvironment(environment);
    process->setProcessChannelMode(channels);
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
        m_waiting = int(places.size()) * 5;
        for (const QString &distro : places) {
            askClaude(distro);
            askCodex(distro);
            askAgy(distro);
            askPi(distro);
            if (distro.isEmpty()) {
                askOthers(distro, Logins::scan(QDir::homePath(), m_claudeFolders, m_codexFolders));
            } else {
                Wsl::run(distro, Logins::script(m_claudeFolders, m_codexFolders), 10'000, this,
                         [this, distro](const QByteArray &output) { askOthers(distro, Logins::parse(output)); });
            }
        }
    });
}

// Each is a whole program started, so not as often as the page may refresh.
void UsageProbe::askOthers(const QString &distro, const QList<Logins::Login> &logins)
{
    const QDateTime now = QDateTime::currentDateTime();
    for (const Logins::Login &login : logins) {
        QDateTime &askedAt = m_askedAt[login.agent + u':' + distro + u':' + login.folder];
        if (askedAt.isValid() && askedAt.secsTo(now) < 290)
            continue;
        askedAt = now;
        ++m_waiting;
        if (login.agent == "claude")
            askClaude(distro, login.folder);
        else
            askCodex(distro, login.folder);
    }
    finish({}, nullptr);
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

void UsageProbe::askClaude(const QString &distro, const QString &folder)
{
    const QString key = "claude:" + distro + u':' + folder;
    const QDateTime now = QDateTime::currentDateTime();
    if (m_retryAt.value(key) > now) {
        finish(key, nullptr);
        return;
    }
    const auto parse = [this, key, distro, folder](const QByteArray &output) {
        if (!output.contains("\x1e" "found\n")) {
            finish(key, nullptr);
            return;
        }
        const QDateTime now = QDateTime::currentDateTime();
        UsageReading reading = Usage::parseClaude(output, now);
        reading.place = place(distro);
        if (!folder.isEmpty()) {
            reading.login = Logins::label({"claude", folder});
            // Nobody is signed in there.
            if (reading.account.isEmpty()) {
                finish(key, nullptr);
                return;
            }
        }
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
        Wsl::run(distro, Usage::claudeScript(withPlan, folder), 70'000, this, parse);
        return;
    }
    const QString tool = QStandardPaths::findExecutable("claude");
    if (tool.isEmpty()) {
        finish(key, nullptr);
        return;
    }
    // The same sections the WSL script prints.
    const auto environment = environmentFor("CLAUDE_CONFIG_DIR", folder);
    runTool(tool, {"auth", "status", "--json"}, environment, 8000, this, [this, tool, parse, folder, environment](const QByteArray &auth) {
        runTool(tool, {"--print", "--strict-mcp-config", "--output-format", "json", "/usage"}, environment, 25'000, this,
                [auth, parse, folder](const QByteArray &usage) {
                    QFile config((folder.isEmpty() ? QDir::homePath() : folder) + "/.claude.json");
                    const QByteArray settings = config.open(QIODevice::ReadOnly) ? config.readAll() : QByteArray();
                    parse("\x1e" "config\n" + settings + "\x1e" "found\nyes\n\x1e" "auth\n" + auth + "\x1e" "usage\n" + usage);
                });
    });
}

void UsageProbe::askCodex(const QString &distro, const QString &folder)
{
    const QString key = "codex:" + distro + u':' + folder;
    QProcess *process = nullptr;
    if (distro.isEmpty()) {
        const QString tool = QStandardPaths::findExecutable("codex");
        if (tool.isEmpty()) {
            finish(key, nullptr);
            return;
        }
        process = new QProcess(this);
        Wsl::hideConsole(*process);
        process->setProcessEnvironment(environmentFor("CODEX_HOME", folder));
        process->setProgram(tool);
        process->setArguments({"app-server"});
    } else {
        process = Wsl::command(distro, Usage::codexCommand(folder), this);
    }
    const auto output = std::make_shared<QByteArray>();
    const auto reported = std::make_shared<bool>(false);
    const auto stop = [this, key, distro, folder, process, output, reported] {
        if (std::exchange(*reported, true))
            return;
        UsageReading reading;
        bool answered = Usage::parseCodex(*output, QDateTime::currentDateTime(), reading);
        reading.place = place(distro);
        if (!folder.isEmpty()) {
            reading.login = Logins::label({"codex", folder});
            answered = answered && !reading.account.isEmpty();
        }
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

void UsageProbe::askAgy(const QString &distro)
{
    const QString key = "agy:" + distro;
    const auto parse = [this, key, distro](const QByteArray &output) {
        std::optional<UsageReading> reading = Usage::parseAgy(output, QDateTime::currentDateTime());
        if (reading)
            reading->place = place(distro);
        finish(key, reading ? &*reading : nullptr);
    };
    if (!distro.isEmpty()) {
        Wsl::run(distro, Usage::agyScript(), 40'000, this, parse);
        return;
    }
    const QString tool = QStandardPaths::findExecutable("agy");
    if (tool.isEmpty()) {
        finish(key, nullptr);
        return;
    }
    const auto environment = QProcessEnvironment::systemEnvironment();
    runTool(tool, {"--help"}, environment, 5000, this, [this, tool, environment, parse](const QByteArray &help) {
        if (Usage::agyHasUsage(help))
            runTool(tool, Usage::agyArguments(), environment, 25'000, this, parse);
        else
            parse({});
    }, QProcess::MergedChannels);
}

void UsageProbe::askPi(const QString &distro)
{
    const auto add = [this, distro](const QList<TokenTurn> &turns) {
        m_pi.insert(distro, turns);
        updatePi();
        finish({}, nullptr);
    };
    if (!distro.isEmpty()) {
        Wsl::run(distro, UsageHistory::piScript(Usage::piDays), 30'000, this,
                 [add](const QByteArray &output) { add(UsageHistory::parseScan(output).pi); });
        return;
    }
    QThreadPool::globalInstance()->start([self = QPointer(this), add, transcripts = m_transcripts, folder = QDir::homePath() + "/.pi/agent/sessions"] {
        const QList<TokenTurn> turns = transcripts->read(folder, UsageHistory::Source::Pi, Usage::piDays);
        QMetaObject::invokeMethod(qApp, [self, add, turns] {
            if (self)
                add(turns);
        });
    });
}

void UsageProbe::setPiBudget(const Usage::PiBudget &budget)
{
    m_piBudget = budget;
    if (hasPi())
        updatePi();
}

bool UsageProbe::hasPi() const
{
    return std::any_of(m_pi.cbegin(), m_pi.cend(), [](const QList<TokenTurn> &turns) { return !turns.isEmpty(); });
}

void UsageProbe::updatePi()
{
    QList<TokenTurn> all;
    for (const QList<TokenTurn> &turns : m_pi)
        all += turns;
    const auto reading = Usage::piReading(UsageHistory::collapse(all), m_piBudget, QDateTime::currentDateTime(),
                                          QLocale::system().firstDayOfWeek());
    // Nothing spent, or no budget, is nothing to show.
    if (reading)
        m_readings.insert("pi", *reading);
    else
        m_readings.remove("pi");
}
