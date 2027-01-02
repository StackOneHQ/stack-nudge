#include "startup.h"

#include <QCoreApplication>
#include <QDir>
#include <QFile>
#include <QSaveFile>
#include <QStandardPaths>

// On either system a file in the right folder is all it takes.
namespace {

QString path()
{
#ifdef Q_OS_MACOS
    return QDir::homePath() + "/Library/LaunchAgents/com.stackonehq.stack-nudge.qt.plist";
#else
    return QStandardPaths::writableLocation(QStandardPaths::ConfigLocation) + "/autostart/stack-nudge.desktop";
#endif
}

QByteArray contents()
{
    QString program = QCoreApplication::applicationFilePath();
#ifdef Q_OS_MACOS
    return R"(<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.stackonehq.stack-nudge.qt</string>
    <key>ProgramArguments</key>
    <array><string>)" + program.toHtmlEscaped().toUtf8() + R"(</string></array>
    <key>RunAtLoad</key>
    <true/>
</dict>
</plist>
)";
#else
    for (const char special : {'\\', '"', '`', '$'})
        program.replace(QLatin1Char(special), QString("\\\\") + QLatin1Char(special));
    program.replace(u'%', "%%");
    return "[Desktop Entry]\nType=Application\nName=StackNudge\nExec=\"" + program.toUtf8() + "\"\n";
#endif
}

}

// Another copy's entry reads as off, so turning it on points it at this one.
bool Startup::isEnabled()
{
    QFile file(path());
    return file.open(QIODevice::ReadOnly) && file.readAll() == contents();
}

void Startup::setEnabled(bool enabled)
{
    if (!enabled) {
        QFile::remove(path());
        return;
    }
    QDir().mkpath(QFileInfo(path()).path());
    QSaveFile file(path());
    if (file.open(QIODevice::WriteOnly)) {
        file.write(contents());
        file.commit();
    }
}
