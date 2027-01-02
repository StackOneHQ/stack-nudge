#include "voiceengine.h"

#include "platform.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QJsonDocument>
#include <QLocalServer>

#include <algorithm>
#include <utility>

using namespace std::chrono_literals;

namespace {

constexpr int protocol = 1;
constexpr int hungExitCode = 70;
// Anything later than this is news you've already seen.
constexpr qint64 staleAfterMs = 60'000;

QString programIn(const QString &folder)
{
    return folder + "/stackvox-engine" + QLatin1String(Platform::exeSuffix);
}

// stackvox's own, so there's one copy of them whoever asked for it: on a Mac
// that's usually the Swift app, which has the same files there.
QString modelFolder()
{
    if (const QString chosen = qEnvironmentVariable("STACKVOX_CACHE_DIR"); !chosen.isEmpty())
        return chosen;
#ifdef Q_OS_WIN
    return qEnvironmentVariable("LOCALAPPDATA") + "/stackvox";
#else
    return QDir::homePath() + "/.cache/stackvox";
#endif
}

// Its own, so that another app's voices aren't spoken to or stopped.
QString pipeFor(const QString &folder, const void *engine)
{
#ifdef Q_OS_WIN
    Q_UNUSED(folder)
    return QString("stack-nudge-voice-%1-%2").arg(QCoreApplication::applicationPid()).arg(quintptr(engine), 0, 16);
#else
    Q_UNUSED(engine)
    return folder + "/engine.sock";
#endif
}

}

VoiceEngine::VoiceEngine(const QString &folder, QObject *parent)
    : QObject(parent), m_folder(folder), m_pipe(pipeFor(folder, this))
{
    m_retry.setSingleShot(true);
    connect(&m_retry, &QTimer::timeout, this, &VoiceEngine::send);
    m_timeout.setSingleShot(true);
    // Long, as checking the files before a download takes a while.
    m_timeout.setInterval(30s);
    connect(&m_timeout, &QTimer::timeout, this, [this] { ended(tr("it stopped answering")); });
    m_poll.setInterval(500ms);
    connect(&m_poll, &QTimer::timeout, this, [this] {
        if (m_queue.isEmpty())
            post({{"command", "status"}});
    });

    connect(&m_process, &QProcess::readyReadStandardError, this, [this] {
        for (const QByteArray &line : m_process.readAllStandardError().split('\n')) {
            if (!line.trimmed().isEmpty())
                m_lastError = QString::fromUtf8(line.trimmed());
        }
    });
    connect(&m_process, &QProcess::errorOccurred, this, [this](QProcess::ProcessError error) {
        if (error == QProcess::FailedToStart)
            ended(m_process.errorString());
    });
    connect(&m_process, &QProcess::finished, this, [this](int code) {
        // It gave up on one line, and is fine to start again.
        if (code == hungExitCode) {
            m_accepted.clear();
            setState(State::Stopped);
            if (!m_queue.isEmpty())
                m_retry.start(0ms);
        } else {
            ended(m_lastError);
        }
    });
}

VoiceEngine::~VoiceEngine()
{
    m_process.disconnect(this);
    if (m_socket)
        m_socket->disconnect(this);
    // Closing its input is what tells it to exit.
    m_process.closeWriteChannel();
    if (m_process.state() != QProcess::NotRunning && !m_process.waitForFinished(1000))
        m_process.kill();
}

bool VoiceEngine::isInstalled() const
{
    return QFileInfo::exists(programIn(m_folder));
}

bool VoiceEngine::hasModel() const
{
    const QString folder = modelFolder();
    return QFileInfo::exists(folder + "/kokoro-v1.0.onnx") && QFileInfo::exists(folder + "/voices-v1.0.bin");
}

void VoiceEngine::speak(const Line &line)
{
    if (line.text.isEmpty())
        return;
    QJsonObject json{{"text", line.text}, {"voice", line.voice}, {"speed", line.speed}};
    if (line.normalize) {
        json.insert("normalize", true);
        json.insert("markdown", false);
    }
    Message message{json, true, line, {}};
    message.age.start();
    m_queue.append(message);
    send();
}

void VoiceEngine::stop()
{
    m_accepted.clear();
    const auto isLine = [](const Message &message) { return message.isLine; };
    // One on its way is stopped by the message after it. Each waits for the
    // last one's answer, or what's said next could be stopped as well.
    m_queue.erase(std::remove_if(m_queue.begin() + (m_socket ? 1 : 0), m_queue.end(), isLine), m_queue.end());
    if (m_process.state() != QProcess::NotRunning)
        post({{"command", "cancel"}});
}

void VoiceEngine::download()
{
    setState(State::Downloading);
    post({{"command", "download"}});
}

void VoiceEngine::cancelDownload()
{
    post({{"command", "cancel-download"}});
}

void VoiceEngine::post(const QJsonObject &json)
{
    m_queue.append({json, false, {}, {}});
    send();
}

void VoiceEngine::start()
{
    m_lastError.clear();
    m_failures = 0;
    if (m_state != State::Downloading)
        setState(State::Loading);
    m_process.setWorkingDirectory(m_folder);
    m_process.setStandardOutputFile(QProcess::nullDevice());
    // One that was killed leaves its socket behind, and the next can't have it.
    QLocalServer::removeServer(m_pipe);
    m_process.start(programIn(m_folder), {"--pipe", m_pipe, "serve", "--exit-with-stdin"});
}

void VoiceEngine::send()
{
    if (m_socket || m_queue.isEmpty() || m_retry.isActive())
        return;
    if (m_process.state() == QProcess::NotRunning) {
        start();
        if (m_queue.isEmpty())
            return;             // it couldn't be
    }
    m_socket = new QLocalSocket(this);
    connect(m_socket, &QLocalSocket::connected, this, [this] {
        m_socket->write(QJsonDocument(m_queue.first().json).toJson(QJsonDocument::Compact) + '\n');
    });
    connect(m_socket, &QLocalSocket::readyRead, this, [this] {
        if (m_socket->canReadLine())
            answered(m_socket->readLine().trimmed());
    });
    connect(m_socket, &QLocalSocket::errorOccurred, this, &VoiceEngine::unanswered, Qt::QueuedConnection);
    if (!m_timeout.isActive())
        m_timeout.start();
    m_socket->connectToServer(m_pipe);
}

void VoiceEngine::done()
{
    if (m_socket) {
        m_socket->disconnect(this);
        m_socket->deleteLater();
        m_socket = nullptr;
    }
}

// Mostly it isn't listening yet.
void VoiceEngine::unanswered()
{
    if (sender() != m_socket)
        return;
    if (m_socket->canReadLine()) {
        answered(m_socket->readLine().trimmed());
        return;
    }
    done();
    m_retry.start(100ms);
}

void VoiceEngine::answered(const QByteArray &reply)
{
    done();
    m_timeout.stop();
    const Message message = m_queue.takeFirst();
    const QString command = message.json["command"].toString();
    if (message.isLine) {
        if (reply == "busy") {
            // It holds two; the rest wait here.
            if (message.age.elapsed() < staleAfterMs) {
                m_queue.prepend(message);
                m_retry.start(500ms);
            }
        } else if (reply != "ok") {
            emit refused(message.line);
        } else {
            m_accepted.append(message.line);
            m_poll.start();
        }
    } else if (command == "status") {
        readStatus(QJsonDocument::fromJson(reply).object());
    } else if (command == "download" && reply != "ok") {
        setState(State::Failed, QString::fromUtf8(reply));
    }
    send();
}

void VoiceEngine::readStatus(const QJsonObject &status)
{
    if (status["protocol"].toInt() != protocol) {
        ended(tr("this version of it isn't supported"));
        return;
    }
    const QString model = status["model"].toString();
    if (model == "downloading") {
        const double total = status["total_bytes"].toDouble();
        setState(State::Downloading, {}, total > 0 ? int(100 * status["received_bytes"].toDouble() / total) : 0);
    } else if (model == "loading") {
        setState(State::Loading);
    } else if (model == "ready" || model == "idle") {
        setState(State::Ready);
    } else if (model == "missing") {
        setState(State::Missing);
    } else {
        setState(State::Failed, status["error"].toString());
    }

    // It doesn't say which failed, only how many, so take it to be the latest
    // of those it has finished with.
    const int failures = status["failures"].toInt();
    const qsizetype left = status["waiting"].toInt() + (status["speaking"].toBool() ? 1 : 0);
    QList<Line> finished;
    while (m_accepted.size() > left)
        finished.append(m_accepted.takeFirst());
    const qsizetype failed = std::min<qsizetype>(finished.size(), failures - std::exchange(m_failures, failures));
    for (const Line &line : finished.last(std::max<qsizetype>(0, failed)))
        emit refused(line);
    if (!m_accepted.isEmpty())
        m_poll.start();
}

void VoiceEngine::ended(const QString &problem)
{
    done();
    m_timeout.stop();
    m_retry.stop();
    const QList<Message> waiting = std::exchange(m_queue, {});
    const QList<Line> accepted = std::exchange(m_accepted, {});
    if (m_process.state() == QProcess::Running) {
        const QSignalBlocker quietly(m_process);
        m_process.kill();
        m_process.waitForFinished(1000);
    }
    setState(State::Failed, problem);
    for (const Line &line : accepted)
        emit refused(line);
    for (const Message &message : waiting) {
        if (message.isLine)
            emit refused(message.line);
    }
}

void VoiceEngine::setState(State state, const QString &problem, int percent)
{
    const bool isNew = state != m_state || problem != m_problem || percent != m_percent;
    m_state = state;
    m_problem = problem;
    m_percent = percent;
    if (state == State::Loading || state == State::Downloading)
        m_poll.start();
    else
        m_poll.stop();
    if (isNew)
        emit changed();
}
