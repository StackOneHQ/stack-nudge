#include "kokorovoices.h"

namespace {

struct Language
{
    char letter;
    const char *name;
    const char *phrases;
};

constexpr Language languages[] = {
    {'a', "American", "en"}, {'b', "British", "en"}, {'f', "French", "fr"},
    {'h', "Hindi", "hi"}, {'i', "Italian", "it"}, {'p', "Brazilian", "pt"}};

const Language *languageOf(const QString &name)
{
    if (!KokoroVoices::contains(name))
        return nullptr;
    for (const Language &language : languages) {
        if (name.front() == QLatin1Char(language.letter))
            return &language;
    }
    return nullptr;
}

}

QStringList KokoroVoices::names()
{
    static const QStringList all = QString(
        "af_alloy af_aoede af_bella af_heart af_jessica af_kore af_nicole af_nova af_river af_sarah af_sky "
        "am_adam am_echo am_eric am_fenrir am_liam am_michael am_onyx am_puck am_santa "
        "bf_alice bf_emma bf_isabella bf_lily bm_daniel bm_fable bm_george bm_lewis "
        "ff_siwis hf_alpha hf_beta hm_omega hm_psi if_sara im_nicola "
        "pf_dora pm_alex pm_santa").split(' ');
    return all;
}

bool KokoroVoices::contains(const QString &name)
{
    return names().contains(name);
}

QString KokoroVoices::label(const QString &name)
{
    const Language *language = languageOf(name);
    return language ? name.at(3).toUpper() + name.mid(4) + ", " + QLatin1String(language->name) : name;
}

QString KokoroVoices::phraseLanguage(const QString &name)
{
    const Language *language = languageOf(name);
    return QLatin1String(language ? language->phrases : "en");
}
