#pragma once

#include <QtTypes>

// Seconds since the keyboard or mouse was last used, or 0 where that can't be
// told.
qint64 idleSeconds();
