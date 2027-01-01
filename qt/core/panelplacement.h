#pragma once

#include <QList>
#include <QPoint>
#include <QRect>
#include <QSize>
#include <QString>

#include <optional>

namespace PanelPlacement {

// The height of the strip at the top of the panel that it is dragged by.
inline constexpr int headerHeight = 40;

// Where to open the panel: where it was left, if enough of its header is still
// on a screen to drag it by, otherwise centered in `fallback`. Unplugging a
// monitor can leave a saved position pointing nowhere.
QPoint position(std::optional<QPoint> saved, QSize size, const QList<QRect> &screens, const QRect &fallback);

// The floating widget, kept whole and clear of the edges of one screen: the one
// its middle is on, or `fallback`.
enum class Corner { TopLeft, TopRight, BottomLeft, BottomRight };
QRect screenOf(const QRect &widget, const QList<QRect> &screens, const QRect &fallback);
Corner nearestCorner(const QRect &widget, const QRect &screen);
// Clear of what a maximized window has there: the minimize, maximize and close
// buttons at the top, and a status bar at the bottom. `hiddenTaskbar` is the
// height of one that slides up over the screen, or 0.
QPoint inCorner(Corner corner, QSize size, const QRect &screen, int hiddenTaskbar = 0);
QPoint inside(const QRect &widget, const QRect &screen);
// "tl", as the config has it. Anything else is the top right.
Corner cornerFrom(const QString &name);
QString cornerName(Corner corner);

}
