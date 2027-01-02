#include "speaker.h"

QStringList Speaker::voices() const
{
    QStringList names;
    for (const Voice &voice : m_voices)
        names.append(voice.name);
    return names;
}

QString Speaker::languageOf(const QString &name) const
{
    for (const Voice &voice : m_voices) {
        if (voice.name == name)
            return voice.language;
    }
    return "en";
}

QString Speaker::voiceFor(const QString &language) const
{
    for (const Voice &voice : m_voices) {
        if (voice.language == language)
            return voice.name;
    }
    return m_voices.isEmpty() ? QString() : m_voices.first().name;
}
