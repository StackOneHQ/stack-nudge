#include "taskbar.h"

#include <QGuiApplication>
#include <QScreen>

#include <windows.h>

#include <shellapi.h>

int Taskbar::hiddenHeight()
{
    APPBARDATA bar{};
    bar.cbSize = sizeof bar;
    if (!(SHAppBarMessage(ABM_GETSTATE, &bar) & ABS_AUTOHIDE))
        return 0;
    if (!SHAppBarMessage(ABM_GETTASKBARPOS, &bar))
        return 48;
    if (bar.uEdge != ABE_BOTTOM)
        return 0;
    const int height = qRound((bar.rc.bottom - bar.rc.top) / QGuiApplication::primaryScreen()->devicePixelRatio());
    // While it's hidden this may be only the sliver left showing.
    return height < 24 ? 48 : height;
}
