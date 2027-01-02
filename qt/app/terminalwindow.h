#pragma once

struct RecentSession;

// Opens a terminal window running Claude Code in the session's folder, resuming
// it if it has an id. The shell stays when Claude exits. False when no terminal
// could be started.
bool openTerminalWindow(const RecentSession &session);
