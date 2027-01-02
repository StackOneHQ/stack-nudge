#include "toast.h"

#include <QSystemTrayIcon>

#include <windows.h>

#include <shellapi.h>

namespace {

// The hidden window Qt owns our tray icon with. Qt has no way to ask for a
// silent notification, so it's asked for on that icon directly.
BOOL CALLBACK findTrayWindow(HWND window, LPARAM found)
{
    DWORD process = 0;
    GetWindowThreadProcessId(window, &process);
    wchar_t name[128] = {};
    GetClassNameW(window, name, 127);
    if (process != GetCurrentProcessId() || !QString::fromWCharArray(name).contains("TrayIconMessageWindow"))
        return TRUE;
    *reinterpret_cast<HWND *>(found) = window;
    return FALSE;
}

template <size_t size>
void copy(wchar_t (&to)[size], const QString &text)
{
    to[text.left(size - 1).toWCharArray(to)] = 0;
}

}

void Toast::show(QSystemTrayIcon &tray, const QString &title, const QString &message)
{
    NOTIFYICONDATAW data{};
    data.cbSize = sizeof data;
    EnumWindows(findTrayWindow, reinterpret_cast<LPARAM>(&data.hWnd));
    data.uFlags = NIF_INFO;
    data.dwInfoFlags = NIIF_USER | NIIF_LARGE_ICON | NIIF_NOSOUND;
    data.hBalloonIcon = tray.icon().pixmap(64, 64).toImage().toHICON();
    copy(data.szInfoTitle, title);
    // With no text Windows shows nothing.
    copy(data.szInfo, message.isEmpty() ? QStringLiteral(" ") : message);
    const bool shown = data.hWnd && Shell_NotifyIconW(NIM_MODIFY, &data);
    if (data.hBalloonIcon)
        DestroyIcon(data.hBalloonIcon);
    if (!shown)
        tray.showMessage(title, message, tray.icon());
}
