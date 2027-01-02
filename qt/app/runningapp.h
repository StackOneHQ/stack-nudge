#pragma once

// A copy that's already running, reached over its pipe.
namespace RunningApp {

// Asks it to show itself. False when there isn't one. Listening can't tell us:
// Windows lets two servers share a pipe name.
bool show();
// Asks it to quit and waits until it has. True when none is left.
bool quit();

}
