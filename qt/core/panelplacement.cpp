#include "panelplacement.h"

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

}
