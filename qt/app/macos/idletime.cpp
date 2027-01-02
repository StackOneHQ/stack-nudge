#include "idletime.h"

#include <CoreGraphics/CoreGraphics.h>

// Any kind of event, and it needs no permission.
qint64 idleSeconds()
{
    return qint64(CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, CGEventType(~0)));
}
