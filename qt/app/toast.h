#pragma once

#include <QString>

class QSystemTrayIcon;

namespace Toast {

// A notification without the system's own sound, since the app plays the one
// you chose. Clicks still arrive as the tray icon's messageClicked.
void show(QSystemTrayIcon &tray, const QString &title, const QString &message);

}
