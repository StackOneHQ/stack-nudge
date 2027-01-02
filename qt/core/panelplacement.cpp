#include "panelplacement.h"

#include <algorithm>

namespace PanelPlacement {

QPoint position(std::optional<QPoint> saved, QSize size, const QList<QRect> &screens, const QRect &fallback)
{
    if (saved) {
        const QRect header(*saved, QSize(size.width(), headerHeight));
        for (const QRect &screen : screens) {
            const QRect visible = header & screen;
            if (visible.width() >= 80 && visible.height() >= headerHeight / 2)
                return *saved;
        }
    }
    return fallback.center() - QPoint(size.width() / 2, size.height() / 2);
}

namespace {
constexpr int inset = 12;
// The tallest title bars, browsers' among them, are 48 or so.
constexpr int titleBar = 52;
constexpr int statusBar = 36;
}

QRect screenOf(const QRect &widget, const QList<QRect> &screens, const QRect &fallback)
{
    for (const QRect &screen : screens) {
        if (screen.contains(widget.center()))
            return screen;
    }
    return fallback;
}

Corner nearestCorner(const QRect &widget, const QRect &screen)
{
    const bool left = widget.center().x() < screen.center().x();
    return widget.center().y() < screen.center().y() ? (left ? Corner::TopLeft : Corner::TopRight)
                                                     : (left ? Corner::BottomLeft : Corner::BottomRight);
}

QPoint inCorner(Corner corner, QSize size, const QRect &screen, int hiddenTaskbar)
{
    const bool left = corner == Corner::TopLeft || corner == Corner::BottomLeft;
    const bool top = corner == Corner::TopLeft || corner == Corner::TopRight;
    return {left ? screen.left() + inset : screen.left() + screen.width() - size.width() - inset,
            top ? screen.top() + titleBar
                : screen.top() + screen.height() - size.height() - std::max(statusBar, hiddenTaskbar + inset)};
}

QPoint inside(const QRect &widget, const QRect &screen)
{
    const QRect free = screen.adjusted(inset, inset, -inset, -inset);
    const QPoint first = free.topLeft();
    const QPoint last = free.bottomRight() - QPoint(widget.width() - 1, widget.height() - 1);
    return {std::clamp(widget.x(), first.x(), std::max(first.x(), last.x())),
            std::clamp(widget.y(), first.y(), std::max(first.y(), last.y()))};
}

Corner cornerFrom(const QString &name)
{
    return name == "tl" ? Corner::TopLeft : name == "bl" ? Corner::BottomLeft
        : name == "br" ? Corner::BottomRight : Corner::TopRight;
}

QString cornerName(Corner corner)
{
    return corner == Corner::TopLeft ? "tl" : corner == Corner::BottomLeft ? "bl"
        : corner == Corner::BottomRight ? "br" : "tr";
}

}
