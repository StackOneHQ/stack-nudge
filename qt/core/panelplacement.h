#pragma once

#include <QList>
#include <QPoint>
#include <QRect>
#include <QSize>

#include <optional>

namespace PanelPlacement {

// The height of the strip at the top of the panel that it is dragged by.
inline constexpr int headerHeight = 40;

// Where to open the panel: where it was left, if enough of its header is still
// on a screen to drag it by, otherwise centered in `fallback`. Unplugging a
// monitor can leave a saved position pointing nowhere.
QPoint position(std::optional<QPoint> saved, QSize size, const QList<QRect> &screens, const QRect &fallback);

}
