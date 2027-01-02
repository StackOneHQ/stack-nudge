#include "terminalfocus.h"

// Not yet: each desktop has its own way, where it has one.
bool TerminalFocus::focus(const NudgeEvent &)
{
    return false;
}

void TerminalFocus::focus(const AgentSession &, QObject *, std::function<void(bool)> done)
{
    done(false);
}

bool TerminalFocus::isFocused(const NudgeEvent &)
{
    return false;
}
