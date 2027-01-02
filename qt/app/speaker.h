#pragma once

#include <QList>
#include <QStringList>

#include <memory>

// The system's own sounds and voices. Nothing to download, and nothing leaves
// the computer.
class Speaker
{
public:
    Speaker();
    ~Speaker();
    Speaker(const Speaker &) = delete;
    Speaker &operator=(const Speaker &) = delete;

    static QStringList sounds();
    static void play(const QString &sound);

    QStringList voices() const;
    // The phrases' code for what a voice speaks, "en" when there are none for it.
    QString languageOf(const QString &voice) const;
    // One that speaks it, or failing that any.
    QString voiceFor(const QString &language) const;
    // Said after anything already being said. `speed` is 1 for normal.
    void speak(const QString &text, const QString &voice, double speed);
    void stop();

private:
    struct Platform;
    // `id` is what the system calls it.
    struct Voice { QString name; QString language; QString id; };

    void findVoices();

    QList<Voice> m_voices;
    std::unique_ptr<Platform> m_platform;
};
