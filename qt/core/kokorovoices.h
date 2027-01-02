#pragma once

#include <QStringList>

// The voices stackvox speaks with, less the Japanese, Mandarin and Spanish
// ones: nobody has checked how those sound, and there are no phrases for them. Each name starts with its language and then
// f or m, "ff_siwis" for a French woman.
namespace KokoroVoices {

QStringList names();
bool contains(const QString &name);
// "Siwis, French".
QString label(const QString &name);
// The phrases' code for what it speaks, and "en" for a voice that isn't one of these.
QString phraseLanguage(const QString &name);

}
