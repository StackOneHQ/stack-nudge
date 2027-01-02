#pragma once

#include <QList>
#include <QString>
#include <QtTypes>

#include <optional>

// Other programs' windows. X11 lets anyone list and raise them. Wayland doesn't,
// so there it's up to the desktop: sway and KDE's can be asked, GNOME's can't.
namespace DesktopWindows {

struct Window
{
    quint64 id = 0;
    quint32 pid = 0;
    QString title;
};

struct Wanted
{
    QList<quint32> pids;    // any of these has it
    quint64 id = 0;         // X11's, if its program said
    QString title;          // part of it, to tell an editor's windows apart
};

// Raises one and gives it the keyboard. False when there's none, or no way to.
bool show(const Wanted &wanted);

// A program may bring its own window forward. sway and KDE's leave it where it is.
bool canRaiseThemselves();

// How many it could be, or 0 when that can't be told.
qsizetype count(const Wanted &wanted);

// The one with the keyboard, where that can be told.
std::optional<Window> inFront();

}
