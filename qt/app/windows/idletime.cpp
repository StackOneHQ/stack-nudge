#include "idletime.h"

#include <windows.h>

qint64 idleSeconds()
{
    LASTINPUTINFO last{sizeof last, 0};
    return GetLastInputInfo(&last) ? (GetTickCount() - last.dwTime) / 1000 : 0;
}
