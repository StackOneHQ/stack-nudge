#pragma once

#include "agentsession.h"
#include "nudgeevent.h"

#include <QObject>

#include <functional>

// Brings an agent's terminal forward, on the right tab where the terminal
// exposes its tabs (Windows Terminal does).
namespace TerminalFocus {

bool focus(const NudgeEvent &event);

// The same for a session nobody has heard from, which takes a moment in WSL.
// Call it while we have the foreground; `done` gets whether it was found.
void focus(const AgentSession &session, QObject *context, std::function<void(bool)> done);

// The event's own tab is already what you're looking at.
bool isFocused(const NudgeEvent &event);

}
