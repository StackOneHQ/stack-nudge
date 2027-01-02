# Service extensions

Status: the host side **shipped in #243**: manifest schema 2, service mode,
tiers, signals and Settings pages. The pilot extension, Away, ships in #245. Parts
still to build are marked *not yet delivered* below. The reference prototype was
the `feat/away-proximity` branch, a built-in version of the first service
extension.

## Why

Extensions today ([docs/extensions.md](../extensions.md)) are **view
extensions**. The host runs `run`, reads one JSON document from stdout, and
renders it as a tab, plus the widget chip for one that opts into `glance`. That
model is deliberately small, and it rules out four things:

1. **Nothing can keep running.** Each refresh is a new process with 12 s and 8 MB
   of stdout, at most every 5 s. A Bluetooth scan, a socket, a file watcher or a
   model kept warm doesn't fit.
2. **Output is only a view.** An extension can't tell the app something it acts
   on, like "the user has left", "mute" or "hold permission prompts".
3. **No input from the app.** The environment is a minimal PATH, HOME, the
   extension's ID and schema, and its declared `STACKNUDGE_EXT_*` keys. It never
   hears about sessions, events or the panel.
4. **Permissions belong to the app.** A child process's TCC access is attributed
   to StackNudge, and usage strings live in the app's Info.plist. An extension
   can't bring its own.

The direction is a **thin core**: an agent stops or asks, and you get nudged.
Everything else (voice, token counting, insights, away detection) becomes an
extension with only the privileges it needs. That gives the internals boundaries
we can reason about and harden. It also lets us run a StackOne-internal
extensions repo and a public one with different trust.

A **service extension** is the missing piece: a long-running, supervised
process that exchanges events with the app.

## What doesn't change

- **Curated, not sandboxed.** Every extension runs as the user. Review is still
  the security control, so tiers decide what the *app* will do on an extension's
  behalf. They don't contain what the extension can do on its own.
- **Install checks.** Hash sidecars, archive inspection, and validating the
  manifest before anything moves into place (docs/extensions.md, "What
  installing checks") apply unchanged.
- **View extensions keep working as they are.** A service extension may also
  render a tab, through the same document schema.

## Manifest

Two new fields. Unknown fields are ignored today, so on their own an older host
would run a service extension as a view extension and wait for a document that
never comes. A service manifest therefore says `"schema": 2`. Older hosts check
`schema` for equality with 1 and refuse anything else with a reason, which is
what we want:

```json
{
  "id": "away",
  "schema": 2,
  "mode": "service",
  "capabilities": ["bluetooth", "signal:presence", "event:idle"],
  "run": "./run"
}
```

The other fields (`name`, `version`, `tab`, `requires`, `config`) are as today; `refresh` doesn't apply to a service.

What the bump touches:

- **The host** accepts manifest schema 1 and 2. A view extension keeps saying 1.
- **The index.** Entries gain `mode`, `capabilities` and `tier`, so a new host can leave out
  what it can't run. Old hosts read the newest index (it's fetched from
  `/releases/latest`), so they will still list a service extension and refuse it
  only at install, at the manifest check. The reason is clear, but it's a wasted
  download, and we accept it.
- **`STACKNUDGE_EXT_SCHEMA`** stays the *document* schema. The manifest schema is
  never passed to the script, so a view extension isn't told "2" and doesn't
  print a schema 2 document.
- **`scripts/package-extensions.sh`** accepts schema 1 and 2, and checks `mode`
  against the schema.

- `mode`: `"view"` (the default, today's behaviour) or `"service"`.
- `capabilities`: what the extension asks the app for. The app can only
  *enforce* what passes through it (signals, events, feed events), and it refuses
  those unless declared and granted. Hardware capabilities such as `bluetooth` are
  declarations for review and for the install prompt, not a gate: a child process
  inherits the app's TCC access whether it declared it or not (docs/extensions.md,
  Trust). See [Privilege tiers](#privilege-tiers).

## Lifecycle

The host owns the process; the extension never daemonises itself.

| When | The host |
|---|---|
| Extension enabled, or app launch with it enabled | starts `run` with the same minimal environment as today, plus `STACKNUDGE_EXT_MODE=service` |
| It exits or crashes | restarts it with backoff of 1 s, 2 s, 4 s … up to 5 min. After 5 crashes in 10 min, it is marked **broken** with its last exit status (or, when the host killed it, why: no `ready` in time, or no `pong`), shown in Settings → Extensions like a refusal |
| It goes silent | sends a `ping` every 30 s. No `pong` within 10 s counts as a hang: kill, then restart under the same backoff |
| Extension disabled, removed or updated, or the app quits | sends `{"type":"stop"}` on stdin, waits 3 s, then SIGTERM, then SIGKILL after 2 s more |
| The app crashes or is force-quit | nothing it can do then: stdin closes, and a service that leaves on EOF is gone. One that ignores EOF is stopped on the next launch, before services start: each running service is recorded in `~/.stack-nudge/services/` with its pid and start time and those of the app that started it. A recorded process still running with the same pid and start time gets SIGTERM, then its group SIGKILL a second later, unless the app that started it is still running too: that is another copy of the app (a dev build beside the installed one), and its services are live |
| The Mac sleeps | nothing special. The process is suspended with everything else, and the next missed `pong` after wake is tolerated once |

One process per extension, at most. The host keeps the process group, so
children die with it.

## Protocol

Newline-delimited JSON, one object per line, both ways. stderr is discarded, as
it is for view extensions today: the docs promise it's safe for debugging noise,
and scripts may print secrets there.

Every message has a `type`. The host's first message carries the protocol
version, and the extension's first message must answer it.

**App → extension (stdin)**

```json
{"type": "hello", "protocol": 1, "capabilities": ["bluetooth", "signal:presence", "event:idle"]}
{"type": "config", "values": {"STACKNUDGE_EXT_AWAY_WAIT": "30"}}
{"type": "event", "name": "idle", "seconds": 42}
{"type": "event", "name": "panel", "open": true}
{"type": "action", "id": "approve", "row": "d1"}
{"type": "ping", "id": 17}
{"type": "stop"}
{"type": "delivered", "id": "d-17"}
{"type": "refused", "id": "d-17", "reason": "That session has ended."}
```

`capabilities` in `hello` is what was **granted**, which may be less than
declared. `config` can arrive again at any point while running, whenever the
user saves the extension's settings, so apply each one as it comes. Events are delivered only for granted `event:*` capabilities.

`action` is a key the user pressed on its tab, resolved against its latest
`document` exactly as a view's is: the selected row's binding first, then the
document's. It's what a view gets as `run --action approve --row d1`, and `row`
is left out for a document-level action. Sent only while the extension is
running and has sent a document of its own: a key pressed while it starts or
restarts, or after a restart before its first document, sends nothing, since
the document on screen came from the process before. It grants nothing, so it needs
no capability. Additive: an extension that predates it skips the type.

**Extension → app (stdout)**

```json
{"type": "ready", "protocol": 1}
{"type": "document", "document": { "schema": 1, "header": {}, "rows": [] }}
{"type": "signal", "name": "presence", "value": "away"}
{"type": "feed", "event": { "title": "Left the desk", "tag": "away", "severity": "info" }}
{"type": "feed", "event": { "title": "Reply for Sam", "message": "Looks good", "key": "draft-1", "action": { "id": "send", "label": "Send" } }}
{"type": "retract", "key": "draft-1"}
{"type": "pong", "id": 17}
{"type": "choices", "key": "STACKNUDGE_EXT_AWAY_PHONE", "options": [{"value": "Pixel", "label": "Pixel · −70 dBm"}]}
{"type": "focus", "session": "claude-4120"}
{"type": "open-panel", "tab": "usage"}
{"type": "deliver", "id": "d-17", "feed": "note-1", "session": "claude-4120", "note": { "title": "Schema change", "body": "…", "from": "Sam" }}
```

- `document` replaces the tab's document, with the same schema and caps as a view
  extension's stdout today (8 MB).
- `signal` sets a named value the app's features read. See [Signals](#signals).
- `feed` posts a feed event to Events, on the same path as the socket's
  `"source":"script"` events (#235), so it can never be a permission prompt. It
  comes from source `extension`, named for the extension, with a cap of 20 per
  extension, so one can't push the user's own events or another extension's out
  of the queue. A socket script that claims that source is read as `script`. `title` is required;
  `message` (up to 4,096 characters, trimmed), `tag`, `severity` (`info`,
  `action`, `alert`), `url` (web links only, as from a script) and `key` are
  optional. A `key` replaces this extension's earlier event with the same key,
  never another poster's.
- An event with a `key` may carry one `action`, `{"id", "label"}`. `⏎` on it in
  Events, labelled with `label`, sends `{"type": "action", "id": "send", "feed":
  "draft-1"}` back instead of opening the link (`O` still opens it, and never
  sends). Its row keeps the extension's icon and colour whatever its tag, so it
  can't pass as another source's. Sending marks it read and takes
  the action off, so a second `⏎` can't send it twice: the extension replaces or
  retracts the event once it has acted. A banner click never sends it. When the
  extension stops, restarts or breaks, its events lose their actions and act as
  ordinary feed events until it posts them again; actions aren't kept in the
  event log, so a restored event has none either.
- `retract` takes this extension's event with that `key` out of Events, for
  when what it stood for was dealt with elsewhere. Both need the `feed`
  capability.
- `choices` offers the values a `dynamic` config key may take right now, for its
  Settings picker (see [Where an extension appears](#where-an-extension-appears)).
  Kept only for a key the manifest declared as `dynamic`; at most 64 options,
  each storable in the config file. Additive: no protocol bump, since unknown
  types are already ignored.
- `focus` brings a session's terminal tab forward, named by the handle
  `event:session` gives it. Needs `session:focus`, and the "Let extensions control
  StackNudge" setting (`STACKNUDGE_EXTENSION_ACTIONS`, off by default).
- `open-panel` shows the panel on a tab: `usage`, `events`, `sessions` or
  `settings/integrations` (Settings, on the GitHub activity toggle). Any
  other tab is refused and logged, and so is any request while a field is being
  edited or a setup, update or uninstall screen is showing. Needs `panel:open` and
  the same setting.
- A feed event from an extension granted `session:deliver` may name a
  `session`, by the handle `event:session` gives it (from any other, it's
  dropped). The row then shows that session's name, in the app's words ("into api
  work"), so it can't say one session and mean another. For an extension
  granted `session:deliver`, `⏎` on it allows one `deliver` into that session
  for two minutes.
- `deliver` asks the app to write a note into that session, which starts a
  turn with it. It's answered once, with `delivered` or `refused` and a reason.
  The app refuses unless the user pressed `⏎` on this extension's event `feed`
  naming this `session` in the last two minutes (each press allows one), the
  session is a running Claude Code session whose messaging socket checked out,
  the note fits (a title up to 256 characters, a body up to 16 KB), any reply
  goes through one of the extension's own MCP tools with a key of 16 to 64
  letters and digits, and the session has had fewer than 6 notes in the last
  minute. The app frames the note, so the agent reads it as a teammate's and
  not the user's, and the extension never sees the socket. Each one that
  reaches the socket leaves a line in Events. See
  [extensions.md](../extensions.md#passing-notes-into-agent-sessions).

Limits: a `document` line up to 8 MB, any other line up to 64 KB, and at most 20
messages a second on average. Past
either, the host drops messages and marks the extension degraded rather than
killing it. Unknown `type`s are ignored, so the protocol grows the same way the
document does: additive only, with a protocol bump for anything that restricts.

## Signals

A signal is how an extension changes what the app does, so each one is defined
by the app, not by the extension. The app owns the name, the allowed values and
what reacts. For the pilot there is one:

| Signal | Values | The app reacts by |
|---|---|---|
| `presence` | `present`, `away` | locking the screen if the user asked for it; later, holding permission prompts, muting voice, showing away in the exchange roster |

At most one extension may hold a given signal. The first to be granted it keeps
it, and the host records that, so it doesn't depend on launch order. A second
one asking is refused, and the refusal is logged (*not yet delivered*: showing it
in Settings and letting the user switch the signal to the newcomer). Removing
or crashing the holder resets the signal to its neutral value (`present`), so a
dead extension can never leave the app locked or muted.

## Events

What the app tells service extensions, each behind an `event:*` capability.
`session`, `usage`, `github` and `settings` are delivered. The others can be declared and
granted, but the host doesn't send them yet (*not yet delivered*).

| Event | Payload | Why |
|---|---|---|
| `idle` | seconds since the last input, every 2 s | so a script needn't call CoreGraphics. The app reads it with one `CGEventSource` call that needs no TCC grant (`IdleTime`, already on main), and a compiled extension can make the same call itself |
| `panel` | `open` | refresh what's on screen when it matters |
| `session` | one session's whole state whenever it starts, changes or ends (below) | token counting, insights, the direct exchange's roster |
| `nudge` | an agent nudge as delivered, without FIFO paths or PIDs (*not yet delivered*) | voice, Slack-style relays |
| `usage` | one quota window whenever its percent used, label or reset changes (below). Delivered | a keypad's usage gauge, a desk light that warns near the limit |
| `github` | one of your open PRs whenever it is new or changes, and once as `gone` when it closes; plus a `status` event when GitHub activity turns on or off (below). Trusted. Delivered | a keypad's PR slots |
| `settings` | a setting changed: key, value, and who changed it (an MCP client, or `stack-nudge`) | extensions that follow the user's settings. Delivered |

`session` is sent for each session that's new or changed, and once as `ended`
when it goes. A service that has just started gets every current session first,
so it never needs to have heard an earlier event:

```json
{"type": "event", "name": "session", "session": "claude-4120", "pid": 4120, "agent": "claude",
 "state": "waiting", "repo": "api", "title": "api work", "claude_session": "5f0c…", "since": 1767100000}
```

`state` is `busy`, `idle`, `waiting` (a permission prompt from it is waiting on
you), `active` (running, but the agent reports no live state) or `ended`.
`session` is the handle, stable for the process's life. `since` (optional, Unix
seconds) is when the session last changed. `repo`, `title` (only a
name someone chose) and `claude_session` are left out when unknown. No paths,
tab names or prompt text: `pid` and `claude_session` are there so a caller seen
elsewhere, such as an MCP bridge, can be matched to its session. The shape is
`SessionSnapshot`, which the MCP server's `sessions_list` reads too, so the
two can't disagree about what waiting means. It's worked out again whenever Events or the
session poll changes, so `waiting` can still show for up to one poll (10 s while
the panel is hidden) after a hook has given up on its prompt.

`usage` is sent for each quota window that's new or changed, and once more with
`state` `gone` when a window stops being reported. A service that has just
started gets every current window first:

```json
{"type": "event", "name": "usage", "id": "claude.short", "client": "claude", "window": "short",
 "label": "5h", "used": 41, "hot": false, "resets_at": 1800000000}
```

`client` is `claude`, `codex`, `agy` or `pi`, the default login of each (other
logins aren't sent). `window` is `short` (the widget's inner ring) or `long`
(outer), and `label` is the widget's own name for it. `used` is a whole percent,
and `hot` is true once it reaches the quota alert threshold. `resets_at` is unix
seconds, left out when the client publishes none. Clients with no data are left
out.

`github` is sent for each of your own open PRs that's new or changed, and once
more with `state` `gone` when it closes or GitHub activity turns off. It is only
sent while GitHub activity is on. A service that has just started gets the
status, then every current PR. Reviews requested of you are never sent:

```json
{"type": "event", "name": "github", "id": "status", "state": "on"}
{"type": "event", "name": "github", "id": "https://github.com/acme/app/pull/7", "repo": "acme/app",
 "number": 7, "title": "Add the companion", "url": "https://github.com/acme/app/pull/7",
 "draft": false, "review": "CHANGES_REQUESTED", "mergeable": "MERGEABLE", "ci": "FAILURE",
 "threads": 2, "threads_more": false}
```

`status` (`on` or `off`) mirrors the GitHub activity setting, so `on` with no PRs
can mean GitHub isn't signed in yet or hasn't been polled. `review`, `mergeable`
and `ci` are GitHub's own values (`reviewDecision`, `mergeable`, the latest
commit's check rollup state) and are left out when GitHub reports none.
`threads` counts unresolved review threads among the last 30; `threads_more` is
true when all 30 are unresolved. General PR comments aren't counted.

## Privilege tiers

Tiers decide which capabilities an extension may be **granted**. Its manifest
decides which it **asks for**.

| Tier | Who | May hold |
|---|---|---|
| **view** | any curated extension | today's view mode only |
| **service** | curated extensions flagged `service` in the index | service mode, `event:idle`, `event:panel`, `event:settings`, `feed`, `session:focus`, `panel:open` |
| **trusted** | first-party extensions flagged `trusted` in the index | also `signal:*`, `event:session`, `event:nudge`, `event:usage`, `event:github`, `session:deliver`, and hardware capabilities (`bluetooth`, `localnetwork`) |

The tier comes from the **index**, not the manifest, so an extension can't
promote itself. The host records the tier at install, in a host-owned file under
`~/.stack-nudge`. An extension runs as the user and could edit that file, so like
everything else here it relies on review, not containment. The file is new: there's no install record today, and the installed version is read from
the manifest itself. The host re-checks the tier on every index fetch: a
demotion revokes the capabilities at once and restarts the process with the
smaller grant. An extension on disk with no index entry, put there by hand, gets
`view`. Each extension's page in Settings → Extensions shows its granted
capabilities (the tier itself isn't shown). Installing one that asks for more than `view` lists what it asks
for and needs confirming.

Hardware capabilities need the app's Info.plist to carry the usage string, as
`NSBluetoothAlwaysUsageDescription` does on the prototype branch. We add those
one at a time, deliberately, and the app asks for the permission only when the
first extension holding that capability starts.

## The pilot: Away

The prototype's pieces map onto this design like this:

| Prototype (`feat/away-proximity`) | Service extension | Stays in the app |
|---|---|---|
| `ProximityMonitor` (CoreBluetooth scan, paired-device filter) | the extension's process | |
| `PresenceTracker` (the rule) | the extension | |
| `IdleTime.seconds()` (already on main) | the extension reads idle itself, or subscribes to `idle` | |
| `ScreenLock.lock()` | | the reaction to `presence: away` |
| Settings → Away rows (phone, wait, lock) | phone and wait as config keys | "Lock screen when away" as an app setting on the `presence` signal |
| `nav.isAway` | | set from the signal |

**What was built** (migration step 2), and where it differs from the table:

- `extensions/away` is the whole extension: `manifest.json` (schema 2, mode
  `service`, `bluetooth` and `signal:presence`), a bash `run` launcher, and
  `away.swift`, one file a reviewer can read top to bottom.
- The rule is the prototype's `PresenceTracker`, with the silence now its own
  setting: away once the Mac has been idle for the configured wait **and** the
  phone hasn't advertised for the configured silence; back on input or an
  advertisement at -80 dBm or stronger; once away, `lastSeen` is forgotten, so
  a phone gone for good locks once. `away --self-test` replays the desk
  recording (adverts at 0, 6, 12, 15 s, then 81 to 146 s, then 221 and 225 s,
  with gaps of 66 and 75 s) and checks it never counts as away with a 10 s wait
  and the shortest silence allowed, 90 s.
- A sleep forgets `lastSeen` too, as Bluetooth going off does, so silence while
  the Mac slept never counts as the phone having gone. It's noticed from the
  clock jumping more than 10 s between one-second ticks, and from NSWorkspace's
  sleep and wake notifications where they reach the process.
- It reads idle time itself with `CGEventSource`, which needs no TCC grant,
  rather than subscribing to `event:idle`, so it needs nothing below `trusted`
  that it doesn't already have.
- The phone is configured by **name** (`STACKNUDGE_EXT_AWAY_PHONE`), not by
  CoreBluetooth identifier as in the prototype: a config field is text the user
  types, and the identifier isn't something anyone can read off their phone.
  Names compare loosely (curly apostrophes made straight, space trimmed, case
  ignored), and the name has to be among the Mac's paired devices. The paired
  device advertising that name becomes the target, and the extension sticks to
  its identifier. If two identifiers with the name have both been heard within
  the silence window, it binds to neither and never goes away until one has
  been silent for the window; a bound one silent for the window while exactly
  one other with the name is heard is replaced by it. Its tab lists the paired
  devices nearby, so the name can be copied from there, and the phone's row
  reads as a signal ("−75 dBm · 3 s ago", "not heard for 4 min"), not a
  connection.
- The wait is `STACKNUDGE_EXT_AWAY_IDLE`, in seconds, 30 when unset, clamped to
  10 to 120. The silence is `STACKNUDGE_EXT_AWAY_SILENCE`, 120 when unset,
  clamped to 90 to 600, above the 75 s an idle phone was measured going quiet.
- Away has no tab (`"surfaces": ["settings"]`, see [Where an extension
  appears](#where-an-extension-appears)); its page is Settings → Extensions →
  Away. It has
  a status line, the Phone picker (offered by the service as `choices`), and
  Idle for and Phone silent for as number pickers.
- The app keeps `ScreenLock`, `nav.isAway` and one setting, **Lock screen when
  away** (`STACKNUDGE_AWAY_LOCK`, default on), drawn as the last row on the
  page of whichever extension holds presence and labelled there as the app's. The prototype's built-in scan and its Phone and Idle rows are gone
  from the app.
- Saving the extension's settings sends the running process a `config` message
  instead of restarting it, so it keeps what it has heard.
- Tiers come from the index as described above: `extensions/tiers.json` in the
  repository, folded into each index entry as `"tier"`, recorded at install and
  re-checked whenever the catalogue loads (the first Settings open in each
  launch, or a reload in the browser). `STACKNUDGE_EXTENSIONS_LOCAL_TIERS=true`
  turns the re-check off, for testing an extension no index lists yet.

**The language.** The extension needs CoreBluetooth, which means Swift (or
Python with PyObjC, which we don't bundle). The proposal was for CI to build and
sign the binary into the release tarball. What the pilot does instead is
compile on the user's Mac: `run` builds `away.swift` with `swiftc -O` into
`.build/` inside the extension's own directory, when the binary is missing or
older than the source, and then `exec`s it. No binary is in the repository or
the release, the package is plain text a reviewer reads in full, and nothing
needs signing. The Command Line Tools that provide `swiftc` are on any Mac that
runs a coding agent, because `git` needs them, and the manifest's `requires`
checks for them at install. The first start after an install or update takes
about 3 s longer with a warm module cache and 15 s or more with a cold one, so
the manifest asks for a 90 s handshake (`handshakeSeconds`, capped at 120 s)
instead of the usual 10 s. See "Compiled extensions"
under Open questions for what this leaves open.

## Migration

Each step is its own PR. Steps 3 and 4 move existing features, which must
work the same before and after. Step 2 ships Away for the first time, as an
installable extension:

1. **Service mode in the host**: lifecycle, protocol, tiers, Settings UI, with
   no extension using it yet. Tests drive a fake extension script.
2. **Away** as the first service extension, replacing the prototype branch.
3. **Voice.** The speech engine already runs out of process (`stackvox serve`,
   registered as a launchd agent and also started by `Speaker`). But the rest
   lives in the app: phrase pools, suppressing speech for the frontmost window,
   mute, the voice and speed settings, retries. Moving it means moving all of
   that behind `event:nudge`, not just who starts the engine.
4. **Token counting and insights**, behind `event:session`. The largest, since the
   Usage and Outcomes tabs read their state directly today.

"Core" afterwards: hooks and the socket, the event queue, banners, permission
prompts, the panel and widget shell, Settings, updates, and the extension host.

## UI

The new surfaces follow AGENTS.md's keyboard rules like any other page:

- **Settings → Extensions** gains each extension's granted capabilities, the
  broken state, and which signal it holds.
- **The install confirmation** for anything above `view` lists what it asks for.

That means key routing in a pure, tested function, footers that list only live
keys, and the README key tables updated in the same change.

## Where an extension appears

**Built** on `feat/away-service-extension`, with Away as its first user. Before
it, every extension got a tab. That suits
one you look at, but Away is set and forget, and a tab would take one of the
nine `⌘1`…`⌘9` slots for a page nobody opens. So the author chooses, with a
manifest field:

```json
{ "surfaces": ["settings"] }
```

- `["tab"]` is the default and today's behaviour. `["settings"]` means no tab.
  As built, the page isn't a sidebar item: every installed extension has one,
  a level below **Settings → Extensions**, whose list shows each extension's
  description and status.
- **The Settings page** shows the extension's config as typed controls: a
  number with a range, a toggle, a fixed set of choices, or choices the running
  service supplies (Away offering the paired phones nearby). Under them, a
  read-only status taken from its document.
- It follows AGENTS.md like the built-in Settings categories: the same keys,
  footers and pure key-routing function.
- As built: the Extensions list opens each page with `→` / `⏎`, `←` goes back,
  and the page holds the status, the settings, the app's lock row for the
  presence holder, what it was allowed in plain words, where it appears, and
  Update and Remove (`⌘⌫`). It replaced the old per-extension config page. The
  browser asks before every install and update, and lists what one above `view`
  asks for, from the index entry's `mode` and `capabilities`; installing
  refuses a package whose manifest differs from that entry. Config keys gain an
  optional `type` (`text`, `toggle`,
  `choice`, `number` with an optional `unit: "seconds"`, `dynamic`), checked at
  parse time and again on save. The status is a readout above the rows rather
  than a selectable row, like About's version. A picker writes only when it
  settles, so a service hears one `config` per change. The page of whichever
  extension holds `presence` also carries the app's own "Lock screen when away"
  row. docs/extensions.md has the details.
- **Any tier** may use it, since it grants nothing.
- **Older hosts** ignore the unknown field and show a tab, which still works.

## Open questions

- **Signing the index.** Today the index is trusted because it's attached to the
  app's own release over HTTPS, and each payload is checked against its sha256.
  Tiers make the index more powerful, so should we sign it (e.g. with the
  release's Developer ID) before `trusted` exists?
- **Battery.** Any persistent process costs power. Do we want a per-extension
  energy note in Settings, or a host-wide "pause service extensions on battery"?
- **Two repos.** An internal StackOne repo and a public one: is the tier
  per-repo (internal = trusted) or per-extension within each index?
- **Compiled extensions.** Away compiles itself on first run rather than
  shipping a binary (see the pilot). That keeps every package reviewable as
  source and needs no signing, but it costs: a user without the Command Line
  Tools can't run it (install refuses with a reason, and `run` exits with one);
  the build is redone when the source changes, not when the toolchain does; the first
  start is a couple of seconds slower; and `.build/` holds an unsigned binary
  the extension wrote for itself, which is no worse than a script but is not
  something Gatekeeper has seen. CI building and signing the binary into the
  release is still the alternative. Either way, do we allow compiled
  extensions from the public repo at all?
  [exchange-extension.md](exchange-extension.md) proposes the CI route for
  the internal marketplace, for the direct exchange's binary.
- **Prompt and tool text.** Is `event:nudge` too much to hand any extension, even
  a trusted one, or should voice stay in core?
