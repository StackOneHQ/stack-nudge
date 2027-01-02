#include "globalhotkey.h"

// Wayland leaves these to the desktop. Running stack-nudge again shows the
// panel, so a shortcut set up there can do that.
struct GlobalHotkey::Platform {};

GlobalHotkey::GlobalHotkey(int, QObject *parent) : QObject(parent) {}
GlobalHotkey::~GlobalHotkey() = default;

bool GlobalHotkey::isAvailable()
{
    return false;
}

bool GlobalHotkey::registerKey(const HotkeySpec &)
{
    return false;
}

void GlobalHotkey::unregisterKey() {}
