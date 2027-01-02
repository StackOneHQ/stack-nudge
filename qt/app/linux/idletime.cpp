#include "idletime.h"

#include <QDBusConnection>
#include <QDBusMessage>

#include <optional>

namespace {

std::optional<qint64> ask(const char *service, const char *path, const char *interface, const char *method)
{
    const QDBusMessage call = QDBusMessage::createMethodCall(service, path, interface, method);
    const QDBusMessage reply = QDBusConnection::sessionBus().call(call, QDBus::Block, 200);
    if (reply.type() != QDBusMessage::ReplyMessage || reply.arguments().isEmpty())
        return std::nullopt;
    return reply.arguments().first().toLongLong() / 1000;
}

}

// No one call works on every desktop: this is GNOME's, then KDE's.
qint64 idleSeconds()
{
    if (const auto idle = ask("org.gnome.Mutter.IdleMonitor", "/org/gnome/Mutter/IdleMonitor/Core",
                              "org.gnome.Mutter.IdleMonitor", "GetIdletime"))
        return *idle;
    return ask("org.freedesktop.ScreenSaver", "/ScreenSaver", "org.freedesktop.ScreenSaver", "GetSessionIdleTime").value_or(0);
}
