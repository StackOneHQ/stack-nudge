#pragma once

#include <QObject>
#include <QString>

#include <functional>

// The text selected in whatever app you're in.
namespace SelectedText {

// Asks the app, and failing that copies it and puts the clipboard back. It
// doesn't copy in a terminal, where Ctrl+C with nothing selected would stop
// what's running. Calls back with nothing when there's no selection.
void read(QObject *context, std::function<void(const QString &)> done);

}
