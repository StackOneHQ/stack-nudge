#pragma once

#include <QString>

// The app a process belongs to, "/Applications/iTerm.app". An editor's
// terminals run in a helper app inside it, so it's the outermost. Empty when it
// isn't in one.
QString appPath(quint32 pid);
