#include "speaker.h"

#include <QCoreApplication>
#include <QDir>
#include <QFileInfo>
#include <QPointer>
#include <QProcess>
#include <QRegularExpression>
#include <QStandardPaths>

#include <algorithm>

// Each line is a program run with the text on its stdin: `say` on a Mac,
// speech-dispatcher's spd-say on Linux.
struct Speaker::Platform
{
    struct Line { QString text; QString voice; double speed; };

    void next()
    {
        if (process.state() != QProcess::NotRunning || queue.isEmpty())
            return;
        const Line line = queue.takeFirst();
        text = line.text;
#ifdef Q_OS_MACOS
        QStringList arguments{"-r", QString::number(qRound(175 * line.speed)), "-f", "-"};
        if (!line.voice.isEmpty())
            arguments << "-v" << line.voice;
        process.start("/usr/bin/say", arguments);
#else
        // -100 to 100 around its normal speed. --wait, or it's over at once and
        // the next would talk over it.
        const int rate = std::clamp(qRound((line.speed - 1) * 100), -100, 100);
        process.start("spd-say", {"--wait", "--pipe-mode", "--rate", QString::number(rate), "--language", line.voice});
#endif
        process.write(text.toUtf8());
        process.closeWriteChannel();
    }

    QProcess process;
    QList<Line> queue;
    QString text;
};

namespace {

QString soundPath(const QString &sound)
{
#ifdef Q_OS_MACOS
    return "/System/Library/Sounds/" + sound + ".aiff";
#else
    return "/usr/share/sounds/freedesktop/stereo/" + sound + ".oga";
#endif
}

// The chime playing now. A child of the app, so it doesn't ring on after it.
QPointer<QProcess> playing;

void hush()
{
    if (playing) {
        playing->disconnect();
        playing->kill();
        playing->deleteLater();
    }
}

}

Speaker::Speaker() : m_platform(std::make_unique<Platform>())
{
    QObject::connect(&m_platform->process, &QProcess::finished, &m_platform->process, [this] { m_platform->next(); });
    findVoices();
}

Speaker::~Speaker()
{
    m_platform->process.disconnect();
    stop();
    m_platform->process.waitForFinished(500);
}

QStringList Speaker::sounds()
{
#ifdef Q_OS_MACOS
    QStringList found;
    for (const QFileInfo &file : QDir("/System/Library/Sounds").entryInfoList({"*.aiff"}, QDir::Files, QDir::Name))
        found.append(file.completeBaseName());
    return found;
#else
    // The short ones, without the alarms and the phone's.
    QStringList found{"bell", "complete", "dialog-information", "dialog-warning", "message", "message-new-instant",
                      "service-login", "window-attention"};
    found.removeIf([](const QString &sound) { return !QFileInfo::exists(soundPath(sound)); });
    return found;
#endif
}

void Speaker::play(const QString &sound)
{
    hush();
    if (sound.isEmpty() || !QFileInfo::exists(soundPath(sound)))
        return;
#ifdef Q_OS_MACOS
    const QString player = "/usr/bin/afplay";
#else
    QString player;
    for (const char *name : {"pw-play", "paplay"}) {
        if (player.isEmpty())
            player = QStandardPaths::findExecutable(name);
    }
    if (player.isEmpty())
        return;
#endif
    playing = new QProcess(qApp);
    QObject::connect(playing, &QProcess::finished, playing, &QObject::deleteLater);
    playing->setStandardErrorFile(QProcess::nullDevice());
    playing->start(player, {soundPath(sound)});
}

void Speaker::findVoices()
{
#ifdef Q_OS_MACOS
    QProcess list;
    list.start("/usr/bin/say", {"-v", "?"});
    if (!list.waitForFinished(3000)) {
        list.kill();
        list.waitForFinished(500);
        return;
    }
    // "Daniel              en_GB    # Hello! My name is Daniel."
    static const QRegularExpression pattern("^(.+?)\\s+(en|fr|hi|it|pt)[_-]\\w+\\s+#");
    for (const QString &line : QString::fromUtf8(list.readAllStandardOutput()).split(u'\n')) {
        const auto match = pattern.match(line);
        if (match.hasMatch() && !voices().contains(match.captured(1)))
            m_voices.append({match.captured(1), match.captured(2), match.captured(1)});
    }
#else
    // Which voice says a language is set up in speech-dispatcher.
    if (!QStandardPaths::findExecutable("spd-say").isEmpty())
        m_voices = {{"English", "en", "en"}, {"French", "fr", "fr"}, {"Hindi", "hi", "hi"}, {"Italian", "it", "it"}, {"Portuguese", "pt", "pt"}};
#endif
}

void Speaker::speak(const QString &text, const QString &name, double speed)
{
    if (text.isEmpty() || m_voices.isEmpty())
        return;
    QString id = m_voices.first().id;
    for (const Voice &voice : std::as_const(m_voices)) {
        if (voice.name == name)
            id = voice.id;
    }
    m_platform->queue.append({text, id, speed});
    m_platform->next();
}

void Speaker::stop()
{
    hush();
    m_platform->queue.clear();
    if (m_platform->process.state() == QProcess::NotRunning)
        return;
    m_platform->process.kill();
#ifndef Q_OS_MACOS
    // The one talking is its server.
    QProcess::startDetached("spd-say", {"--cancel"});
#endif
}
