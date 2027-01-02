#include "toast.h"

#include <QSystemTrayIcon>

// Neither system makes a sound for these by itself.
void Toast::show(QSystemTrayIcon &tray, const QString &title, const QString &message)
{
    tray.showMessage(title, message, tray.icon());
}
