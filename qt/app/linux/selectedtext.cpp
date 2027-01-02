#include "selectedtext.h"

#include <QClipboard>
#include <QGuiApplication>
#include <QTimer>

// Selecting text is enough to offer it here, with nothing to copy.
void SelectedText::read(QObject *context, std::function<void(const QString &)> done)
{
    QTimer::singleShot(0, context, [done = std::move(done)] {
        done(QGuiApplication::clipboard()->text(QClipboard::Selection).trimmed());
    });
}
