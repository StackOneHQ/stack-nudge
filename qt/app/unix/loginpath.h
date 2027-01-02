#pragma once

#include <functional>

class QObject;

// Opened from the Finder, the Dock or a launcher, an app gets a PATH with
// hardly anything in it, and claude, codex and gh aren't found.
namespace LoginPath {

// Takes the one your login shell sets up, then calls `done`, also when that
// fails or is slow.
void adopt(QObject *context, std::function<void()> done);

}
