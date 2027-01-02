#pragma once

#include <QString>

// What differs by system in the parts that are otherwise the same everywhere.
namespace Platform {

#if defined(Q_OS_WIN)
inline constexpr bool hasWsl = true;
inline constexpr char exeSuffix[] = ".exe";
inline constexpr char stopSound[] = "Windows Notify System Generic";
inline constexpr char permissionSound[] = "Windows Message Nudge";
#elif defined(Q_OS_MACOS)
inline constexpr bool hasWsl = false;
inline constexpr char exeSuffix[] = "";
inline constexpr char stopSound[] = "Glass";
inline constexpr char permissionSound[] = "Ping";
#else
inline constexpr bool hasWsl = false;
inline constexpr char exeSuffix[] = "";
inline constexpr char stopSound[] = "complete";
inline constexpr char permissionSound[] = "message-new-instant";
#endif

// Where something is when it isn't in a distro.
inline QString thisComputer()
{
#if defined(Q_OS_WIN)
    return QStringLiteral("Windows");
#elif defined(Q_OS_MACOS)
    return QStringLiteral("This Mac");
#else
    return QStringLiteral("This computer");
#endif
}

}
