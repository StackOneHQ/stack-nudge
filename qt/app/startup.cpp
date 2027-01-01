#include "startup.h"

#include <QCoreApplication>
#include <QDir>
#include <QSettings>

namespace {

const QString name = QStringLiteral("StackNudge");

const QString runKey = QStringLiteral("HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Run");

QString command()
{
    return u'"' + QDir::toNativeSeparators(QCoreApplication::applicationFilePath()) + u'"';
}

}

// Another copy's entry reads as off, so turning it on points it at this one.
bool Startup::isEnabled()
{
    return QSettings(runKey, QSettings::NativeFormat).value(name).toString() == command();
}

void Startup::setEnabled(bool enabled)
{
    QSettings key(runKey, QSettings::NativeFormat);
    if (enabled)
        key.setValue(name, command());
    else
        key.remove(name);
}
