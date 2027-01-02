#include "speaker.h"

#include <QDir>
#include <QFileInfo>

#include <algorithm>
#include <cmath>

#include <windows.h>

#include <mmsystem.h>
#include <sapi.h>

namespace {

QString soundPath(const QString &sound)
{
    return qEnvironmentVariable("SystemRoot", "C:\\Windows") + "\\Media\\" + sound + ".wav";
}

QString take(LPWSTR text)
{
    const QString taken = QString::fromWCharArray(text ? text : L"");
    CoTaskMemFree(text);
    return taken;
}

// From a voice's language attribute, "809" for British English.
QString languageCode(const QString &attribute)
{
    switch (PRIMARYLANGID(attribute.section(u';', 0, 0).toUInt(nullptr, 16))) {
    case LANG_FRENCH:     return "fr";
    case LANG_HINDI:      return "hi";
    case LANG_ITALIAN:    return "it";
    case LANG_PORTUGUESE: return "pt";
    default:              return "en";
    }
}

}

Speaker::Speaker()
{
    // Qt has done this for the app; the tests' platform hasn't.
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    findVoices();
}

Speaker::~Speaker()
{
    stop();
    if (m_speech)
        m_speech->Release();
}

// The short ones. The rest are alarms, ringtones and Windows' own events.
QStringList Speaker::sounds()
{
    QStringList found;
    for (const char *name : {"chimes", "chord", "ding", "notify", "tada", "Windows Background", "Windows Balloon",
                             "Windows Ding", "Windows Exclamation", "Windows Foreground", "Windows Message Nudge",
                             "Windows Notify", "Windows Notify Calendar", "Windows Notify Email", "Windows Notify Messaging",
                             "Windows Notify System Generic", "Windows Proximity Connection",
                             "Windows Proximity Notification", "Windows Unlock"}) {
        if (QFileInfo::exists(soundPath(name)))
            found.append(name);
    }
    return found;
}

void Speaker::play(const QString &sound)
{
    if (!sound.isEmpty())
        PlaySoundW(reinterpret_cast<LPCWSTR>(soundPath(sound).utf16()), nullptr, SND_FILENAME | SND_ASYNC | SND_NODEFAULT);
}

void Speaker::findVoices()
{
    // The newer voices first. The older "Desktop" ones are mostly the same
    // people, recorded at lower quality.
    for (const wchar_t *category : {L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech_OneCore\\Voices",
                                    L"HKEY_LOCAL_MACHINE\\SOFTWARE\\Microsoft\\Speech\\Voices"}) {
        ISpObjectTokenCategory *tokens = nullptr;
        if (FAILED(CoCreateInstance(CLSID_SpObjectTokenCategory, nullptr, CLSCTX_ALL, IID_ISpObjectTokenCategory,
                                    reinterpret_cast<void **>(&tokens))))
            return;
        IEnumSpObjectTokens *each = nullptr;
        if (SUCCEEDED(tokens->SetId(category, FALSE)) && SUCCEEDED(tokens->EnumTokens(nullptr, nullptr, &each)) && each) {
            ISpObjectToken *token = nullptr;
            while (each->Next(1, &token, nullptr) == S_OK) {
                LPWSTR id = nullptr, name = nullptr, language = nullptr;
                token->GetId(&id);
                if (ISpDataKey *attributes = nullptr; SUCCEEDED(token->OpenKey(L"Attributes", &attributes))) {
                    attributes->GetStringValue(L"Name", &name);
                    attributes->GetStringValue(L"Language", &language);
                    attributes->Release();
                }
                Voice voice{take(name).remove("Microsoft ").remove(" Desktop"), languageCode(take(language)), take(id)};
                if (!voice.name.isEmpty() && !voices().contains(voice.name))
                    m_voices.append(voice);
                token->Release();
            }
            each->Release();
        }
        tokens->Release();
    }
    std::sort(m_voices.begin(), m_voices.end(), [](const Voice &a, const Voice &b) { return a.name < b.name; });
}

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

void Speaker::speak(const QString &text, const QString &name, double speed)
{
    if (text.isEmpty())
        return;
    if (!m_speech && FAILED(CoCreateInstance(CLSID_SpVoice, nullptr, CLSCTX_ALL, IID_ISpVoice,
                                             reinterpret_cast<void **>(&m_speech))))
        return;
    for (const Voice &voice : std::as_const(m_voices)) {
        if (voice.name != name)
            continue;
        ISpObjectToken *token = nullptr;
        if (SUCCEEDED(CoCreateInstance(CLSID_SpObjectToken, nullptr, CLSCTX_ALL, IID_ISpObjectToken,
                                       reinterpret_cast<void **>(&token)))) {
            if (SUCCEEDED(token->SetId(nullptr, reinterpret_cast<LPCWSTR>(voice.token.utf16()), FALSE)))
                m_speech->SetVoice(token);
            token->Release();
        }
    }
    // -10 to 10, a third to three times as fast.
    m_speech->SetRate(std::clamp(std::lround(10 * std::log(speed) / std::log(3.0)), -10L, 10L));
    // Not as markup: the name in it is a folder's, or one you typed.
    m_speech->Speak(reinterpret_cast<LPCWSTR>(text.utf16()), SPF_ASYNC | SPF_IS_NOT_XML, nullptr);
}

void Speaker::stop()
{
    PlaySoundW(nullptr, nullptr, 0);
    if (m_speech)
        m_speech->Speak(nullptr, SPF_ASYNC | SPF_PURGEBEFORESPEAK, nullptr);
}
