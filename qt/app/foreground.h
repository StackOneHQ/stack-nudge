#pragma once

// On a Mac a window can't take the keyboard until its app is in front, and the
// app before it doesn't come back by itself. Elsewhere Qt's own calls do both.
namespace Foreground {

void take();
// Only while we still have it: a terminal may have been opened since.
void giveBack();

}
