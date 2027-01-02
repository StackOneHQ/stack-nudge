# StackNudge in Qt

The panel in C++ and Qt 6, to become the one app for Windows, macOS and Linux.
Until it does everything the macOS app in `panel/` does, that one carries on;
they share no code.

| | |
|-|-|
| Windows | In use, and everything below is about it unless it says otherwise |
| macOS | Runs, notifies and opens an agent's tab in iTerm2. Voices and Terminal's tabs haven't been tried |
| Linux | Works, except for the gaps [below](#on-linux). Tried with real terminals on X11, sway and KDE's Wayland, not yet on somebody's own desktop |

**Works today:** tray icon, notifications and reminders, a global hotkey;
approving and denying Claude Code and Codex prompts; jumping to an agent's
terminal, on the right tab in Windows Terminal; the Events (with history),
Sessions, Usage and Settings pages; connecting agents from Settings; starting at
login. Agents can run in Windows or in WSL.

Usage shows the limits of Claude Code, Codex and Antigravity, and what pi has
used of a budget you set. It also graphs tokens over the last day, and Sessions can start and resume
Claude Code, flag stalled sessions and warn when a context fills up. Outcomes
shows what agents spent by ticket and branch, and how much of it shipped.

A PRs tab lists your pull requests and the ones to review, and what changes on
them shows in Events.

Each kind of nudge has a sound you can choose, or is said aloud.

A floating widget can show your limits and who's running while the panel is
closed.

Slack can message you when you're away from the computer.

Cursor, Gemini, Antigravity and pi can be connected too. They say when they're
done, and Gemini and Antigravity when they need approval, which you give in
their own terminal. None of the four has been tried with the real agent yet.

**Not yet:** the animated companion, extensions, MCP, and usage for Gemini.

## Installing

Run `stack-nudge-<version>-windows-x64-setup.exe` from the
[latest release](https://github.com/StackOneHQ/stack-nudge/releases/latest). It
installs for you alone, in `%LOCALAPPDATA%\Programs\StackNudge`, and needs no
admin rights. It isn't signed yet, so Windows warns about it: **More info**, then
**Run anyway**.

It looks for a new version every two hours. **Settings → App → Updates** shows
one that's out, and `⏎` offers to install it: StackNudge downloads the
installer, checks it against the published checksum, then closes and opens
again. Prompts waiting at that moment go back to the agent's own.

Uninstalling, from Windows' own list of apps, takes the hooks out of your agents'
settings in Windows and in WSL distros that are running. In one that isn't,
they stay. `~/.stack-nudge` is kept.

## Building

Needs Qt 6.5+ and a C++20 compiler. Everything can live in one folder, with no
admin rights:

```bat
mkdir C:\stack-nudge-dev && cd C:\stack-nudge-dev
python -m venv venv
venv\Scripts\python -m pip install aqtinstall cmake ninja
venv\Scripts\python -m aqt install-qt windows desktop 6.8.3 win64_mingw -O Qt
venv\Scripts\python -m aqt install-tool windows desktop tools_mingw1310 -O Qt
```

From WSL, `STACKNUDGE_WIN_DEV=/mnt/c/stack-nudge-dev qt/build-windows.sh` then
builds, runs the tests and leaves a runnable copy in `dist\`; on Windows itself
that's `qt\build.cmd C:\stack-nudge-dev`. A StackNudge
that's running keeps running the old version until you restart it.

With `installer` after either, it makes `dist-installer\` too. That needs
[Inno Setup](https://jrsoftware.org/isdl.php) in `inno\`, which its own installer
puts there with `/PORTABLE=1 /CURRENTUSER /DIR=C:\stack-nudge-dev\inno`.

`stack-nudge.exe --screenshot out.png [page]` renders a page with sample data.

`STACKNUDGE_HOME`, `STACKNUDGE_PIPE` and `STACKNUDGE_WSL_HOME` move its
settings, its pipe and the WSL home folder it looks in, for testing beside a
copy in use.

On macOS and Linux, with [Qt](https://www.qt.io) from anywhere:

```sh
cmake -S qt -B build -DCMAKE_PREFIX_PATH=<Qt>/6.8.3/<macos or gcc_64>
cmake --build build --parallel 4 && ctest --test-dir build
```

With Xcode 26, linking Qt 6.8 stops at `framework 'AGL' not found`, which its SDK
no longer has. Nothing here uses it, so give the first command another in its place:
`-DWrapOpenGL_AGL="$(xcrun --show-sdk-path)/System/Library/Frameworks/OpenGL.framework"`.

On a Mac that makes `StackNudgeQt.app`, and `qt/package-macos.sh` puts Qt inside
it so that it runs on others. CI attaches one to each pull request that changes
`qt/`, for Apple silicon. It isn't signed: after unzipping it, run
`xattr -dr com.apple.quarantine StackNudgeQt.app`.

## Trying it on a Mac

It sits beside the Swift app, with its own name, permissions and login item, but
both use `~/.stack-nudge`. To keep this one apart from your real settings and
history, start it from a terminal:

```sh
STACKNUDGE_HOME=/tmp/stack-nudge-qt ./StackNudgeQt.app/Contents/MacOS/StackNudgeQt
```

Agents started without that variable look for the app in `~/.stack-nudge`, so
start them with it too. Both apps ask for `⌘⌥N`, so quit the Swift one, or set
`STACKNUDGE_PANEL_HOTKEY` in the config.

macOS asks for Automation the first time it opens a tab in Terminal or iTerm2,
and for Accessibility the first time it reads a selection aloud. Without them it
opens the app but not the tab, and can't read.

An agent in tmux opens in whichever terminal last used its session, turned to its
window and pane; in iTerm2 that works with `tmux -CC` too. With nothing attached
to the server there's nowhere to open it.

To try stackvox's voices, take `stackvox-engine-aarch64-apple-darwin` from the
[engine workflow](https://github.com/StackOneHQ/stackvox/actions/workflows/engine.yml)
until a release has it, and unpack it:

```sh
mkdir -p ~/.stack-nudge/voice-engine
tar xzf stackvox-engine-*-macos-arm64.tar.gz --strip-components 1 -C ~/.stack-nudge/voice-engine
xattr -dr com.apple.quarantine ~/.stack-nudge/voice-engine
```

## On Linux

There's no shortcut of its own, as Wayland leaves those to the desktop: set one
up there that runs `stack-nudge`, which shows the panel of the copy that's
running. Sounds need `pw-play` or `paplay`, voices `spd-say`, and Slack's token
`secret-tool`. On Wayland it runs through XWayland where there is one, or its
windows couldn't be placed.

Opening an agent's terminal brings its window forward on X11, and on Wayland in
sway and KDE. Other Wayland desktops have no way to ask, so there only GNOME
Terminal is asked to come forward by itself. It opens the right tab in Konsole
and GNOME Terminal, in WezTerm, and in kitty if its config has
`allow_remote_control` and `listen_on`. In tmux it turns to the pane too. On sway
it can't tell which of several GNOME Terminal windows has the tab.

`test_app liveTerminals`, with `STACKNUDGE_LIVE_DESKTOP=1`, tries it with every
terminal that's installed. It opens and closes their windows, so give it a
desktop of its own, such as Xvfb with a window manager. On KDE's Wayland set it
to `kwin`, and watch: alpha, beta and alpha should come forward in turn.

## Connecting agents

Start StackNudge, press `Ctrl+,`, open **Agents** and press `⏎` on
one. That adds its hooks to its settings, `~/.claude/settings.json` for Claude
Code, in Windows or in WSL, and first saves the file as `*.stack-nudge-backup`.
pi has no hooks, so it gets an extension,
`~/.pi/agent/extensions/stack-nudge.ts`. Only agents whose folder is there are
listed. `⏎`
again takes them out; do that before deleting a copy you built. After moving it, a row
reads "Needs updating" until you press `⏎` on it.

What it adds in WSL, if you'd rather do it by hand or try it with
`claude --settings <file>`:

```json
{
  "hooks": {
    "Stop": [{ "hooks": [{ "type": "command", "timeout": 30,
      "command": "WSLENV=\"$WSLENV:WSL_DISTRO_NAME:CLAUDE_CODE_ENTRYPOINT\" /mnt/c/stack-nudge-dev/dist/stack-nudge-hook.exe claude-code stop" }] }],
    "PermissionRequest": [{ "hooks": [{ "type": "command", "timeout": 600,
      "command": "WSLENV=\"$WSLENV:WSL_DISTRO_NAME:CLAUDE_CODE_ENTRYPOINT\" /mnt/c/stack-nudge-dev/dist/stack-nudge-hook.exe claude-code permission" }] }]
  }
}
```

`WSLENV` is what carries those two variables into a Windows program. Without
them, headless runs nudge too, and a turn that only launched a background
subagent reads as finished. On Windows itself the command is just the path and
its two arguments.

## Keys

`Ctrl` is `⌘` on a Mac. The rules in [AGENTS.md](../AGENTS.md) apply.

| Key | On every page |
|-----|--------|
| `Ctrl+Alt+N` | Show the panel; hide it when it has focus |
| `Ctrl+←` / `Ctrl+→`, `Ctrl+1`…`6` | Change tab |
| `Ctrl+,` | Settings |
| `↑ ↓`, `Ctrl+↑ ↓` | Move or scroll; first / last |
| `Esc` | Cancel a text field or a recording, otherwise hide the panel |

| Key | On Events |
|-----|--------|
| `⏎` | Approve a waiting prompt, otherwise open the terminal |
| `O` | Open the terminal; a waiting prompt goes back to the agent |
| `⌫` / `Delete` / `R` | Deny a waiting prompt, otherwise dismiss |
| `S` / `⇧S` | Snooze a waiting prompt for 5 / 15 minutes |
| `U` / `A` | Toggle read; mark all read |
| `M` | Mute, or resume |
| `F` | The chips above the list, one for each kind of event. `← →` move, `Space` or `⏎` shows or hides a kind, `⇧⏎` shows only that one, `F` or `↓` goes back. Prompts always show |
| `H` | History. There, type or `/` to search, `⏎` opens the session if it's running, or the link, `←` goes back |
| `Space` / `→` / `←` | Show or hide the comments behind a pull request's row |
| `C` | Clear everything that isn't from an agent; `C` again confirms, any other key backs out |

| Key | On Sessions |
|-----|--------|
| `⏎` | Open its terminal |
| `N` | Rename |
| `M` | Mute or unmute its notifications |
| `Ctrl+⌫` | End it |
| `O` / `T` | Resume a recent Claude Code session / start one in a folder. `↑ ↓` and `⏎` choose, `Esc` closes the menu |

| Key | On Usage |
|-----|--------|
| `→` / `←` | From the limits to a graph for each agent, and back |
| `↑ ↓`, `W` | On a graph: what it measures, and over how many hours |
| `R` | Refresh |
| `P` | On the limits, pause or resume checking them |

pi has no limits of its own, so its tokens are counted from its transcripts
against a budget a day, and seven times that a week. Settings, under Usage, has
one for models that cost money and one for local ones, once pi has been used.
Going over stops nothing.

| Key | On Outcomes |
|-----|--------|
| `→` / `←` | From the overview to the tickets, and back |
| `W` | On the overview, the last 24 hours, 7, 30 or 90 days |
| `⏎` | On a ticket, open it, or its pull request |
| `⌫` | On a ticket or branch, remove it from the list |

| Key | On PRs |
|-----|--------|
| `⏎` | Open it on GitHub |

**Settings → GitHub → GitHub activity and PRs tab** turns these on. It's
off by default and checks every 3 minutes, through the `gh` CLI, in Windows first
and then any WSL distro that's running. The first check announces nothing. `⏎` or
`O` on one of its events opens the link and marks it read, `⌫` removes it. What
it has announced is in `github-feed.json`.

Scripts can post events too: one line of JSON to the pipe, as in
[notifications.md](../docs/notifications.md#feed-events).

A turn is recorded when it ends in a git repo; for repos in Windows that needs
Git for Windows. **Settings → GitHub** also adds pull requests to Outcomes, read
through the `gh` CLI where the repo is. `STACKNUDGE_TICKET_URL` in the config links tickets,
e.g. `https://linear.app/acme/issue/{key}`.

`T` offers the folders of recent sessions, or the git checkouts directly under
`STACKNUDGE_CHECKOUTS_ROOT` when the config sets it (`~/src` or `C:\src`).

**Slack** messages you when a prompt comes in and you've been away for five
minutes, or for a prompt you've been reminded of. It needs a Slack app of your
own with a bot token (`chat:write`, and `users:read.email` with `users:read` to
look you up). Copy the token and choose **Settings → Slack → Paste Slack setup**;
JSON with `bot_token` and `member_id` sets both at once. Your git email is sent
to Slack to find your member ID, unless you paste that. **Send a test message**
turns it on.

Messages say who is waiting and where, not what for, unless **Include what it's
asking** is on. Finished turns are off by default, and go out at most every 15
minutes. Muting everything doesn't stop Slack; muting a session does. The token is
in Windows' Credential Manager, the Mac's Keychain or Linux's Secret Service, as
`stack-nudge-slack`. One in the config as
`STACKNUDGE_SLACK_BOT_TOKEN` is moved there at the next start.

| Key | On Phrases |
|-----|--------|
| `Space` | Turn one that comes with StackNudge on or off |
| `/` | Add one, beside the ones you're among. `%s` is the project's name |
| `Ctrl+⌫` | Remove one you added |
| `←` | Back to Settings |

**Settings → Appearance → Floating widget** shows a small pill while the panel is
closed: the limit that runs out first as the inner ring, the longer one as the
outer, and the running sessions in turn, or how many prompts are waiting. Click
it to open the panel, or drag it; it snaps to the nearest corner, clear of window
buttons, status bars and a taskbar that hides, unless **Snap to corners** is off. It's off by default, because sessions are then checked every 30
seconds all the time, in Windows and in distros that are running.

Sounds and voices are Windows' own, so nothing is downloaded. Settings, Time &
language, Speech in Windows adds voices. Turning on **Settings → Voice** says a
phrase with the project's name in place of the sound; **Edit phrases** there
opens the page above. They come from `phrases/`, in the language of the voice,
and your changes are in `phrases.user.json`, in the macOS app's format.

Better ones come from [stackvox](https://github.com/StackOneHQ/stackvox), by way
of `stackvox-engine`, its native program. It isn't part of StackNudge: it uses
espeak-ng, which is GPL-3.0, so it stays a program of its own. Unpack the archive
for your system so that the program is right inside `~/.stack-nudge/voice-engine`
(`%USERPROFILE%\.stack-nudge\voice-engine` on Windows), then restart StackNudge.
**Settings → Voice → Stackvox voices** downloads its voices (354 MB), and they
join the system's own under **Voice**. They're kept where stackvox keeps them, so
a Mac with the Swift app's voices has nothing to download. The engine starts when
there's something to say, and exits with StackNudge. Anything it can't say is
said by a system voice.

`Ctrl+Alt+S` reads aloud what's selected in the app you're in, and again stops it;
**Settings → Voice** changes the shortcut. Where an app won't say what's selected,
it's copied, and the text that was on the clipboard put back. That isn't done in
terminals and editors, where `Ctrl+C` with nothing selected would stop what's
running.

In Settings, `→` or `⏎` opens a category and `←` leaves
it; `⏎` or `Space` changes a row, and on a value starts choosing, when `←`
and `→` step through it.

Clicking an event or a notification opens the terminal. It never approves.

`STACKNUDGE_SUBAGENT_NUDGES=off` in the config leaves out prompts from subagents,
which then only show in the agent's own terminal.

Settings are kept in `%USERPROFILE%\.stack-nudge\config`, in the macOS app's
format, next to the history (`events.jsonl`), session names
(`sessions.json`) and outcomes (`handoffs.jsonl`).

Drag the panel by its header. It opens where you left it, including after a
restart; the position is kept in `windows-state.ini`, or `qt-state.ini`
outside Windows, in the same folder.

## How it fits together

- `core/`: events, sessions, usage, settings, key routing, payload rules and the
  pipe server. No UI or calls to any one system.
- `hook/`: `stack-nudge-hook`, which agents run.
- `app/`: the tray app. What each system does its own way has one header here and
  a version in `windows/`, `macos/`, `linux/` or, where those two agree, `unix/`.

An empty distro means this computer everywhere, so a Mac or a Linux machine is
Windows with no WSL.

Sessions in WSL come from a short script run in each distro, and limits from
`claude /usage`, `codex app-server` and `agy usage`, run where you're signed in. Only distros
already running are asked, and sessions only while the panel or the widget is
showing, so WSL can still shut down. StackNudge never reads a token.

Claude Code and Codex keep another login in a folder of its own, set with
`CLAUDE_CONFIG_DIR` or `CODEX_HOME`. Each gets its own row on Usage, asked at
most every five minutes. They're found up to two levels under your home folder
and, in WSL, from what's running; list any others, separated by commas, in
`STACKNUDGE_CLAUDE_CONFIG_DIRS` and `STACKNUDGE_CODEX_HOMES` in the config. The
token graphs and Sessions' context sizes only cover the usual folders so far.

Windows can't tell which tab a WSL session is in, so opening one writes a unique
title to its terminal for a moment, finds the tab showing it and puts the old
title back.

`core/hookpayload.cpp` and `core/agentquestion.cpp` are ports of rules in
`notify.sh` and `panel/AgentQuestion.swift`. Change them together.

### Protocol

The app listens on the named pipe `stack-nudge-panel-<user>`, or on a Mac and
Linux the socket `~/.stack-nudge/panel-qt.sock`, open to that user only. A hook connects and writes one line of JSON, with the field names
`notify.sh` uses, plus `tab_pid`: the process the terminal started for the tab, and except
in Windows `tty`, which says the same.

- `has_action_button` false: the app reads the line and hangs up.
- `has_action_button` true: the hook keeps the connection open, and the app
  writes `allow`, `deny` or `release` and hangs up. `release` means "use your own
  prompt", and so does hanging up without a word.

The open connection takes the place of the macOS version's FIFO and hook pid:
when a hook dies, its connection drops and the prompt stops being answerable.
