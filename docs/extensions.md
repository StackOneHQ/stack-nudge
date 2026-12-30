# Writing a stack-nudge extension

An extension is a directory containing a manifest and an executable. stack-nudge
runs the executable, reads one JSON document from its stdout, and renders that
document as a tab.

There is no API to link against and no native code. Anything that can print JSON
works — a shell script, a Python file, a compiled binary.

```
~/.stack-nudge/extensions/derby/
    manifest.json
    run              # executable, any shebang
```

Extensions are **curated, not sandboxed**. The script runs as you, with your
permissions. Nothing installs that did not come through a reviewed pull request
into the catalogue it is published from. That review is the security control, so an extension is
read as code, not as content. See [Trust](#trust) below for what that does and
does not buy.

---

## The manifest

```json
{
  "id": "derby",
  "name": "Token Derby",
  "version": "1.2.0",
  "schema": 1,
  "tab": { "label": "Derby" },
  "run": "./run",
  "requires": ["python3"],
  "config": ["STACKNUDGE_EXT_DERBY_ORG"],
  "refresh": { "onOpen": true, "intervalSeconds": 30, "whileFocusedOnly": true }
}
```

| Field | Required | Notes |
|---|---|---|
| `id` | yes | `^[a-z0-9][a-z0-9-]{0,31}$`, and **must equal the directory name**. It becomes a path component, so it is validated before it is ever used as one. |
| `name` | yes | Human-readable. Used as the tab label when `tab.label` is absent. |
| `version` | yes | Yours to manage; the host only records it. |
| `schema` | yes | `1`. (`2` is also read, for service mode below.) Anything else is refused outright — see [Versioning](#versioning). |
| `tab.label` | no | Defaults to `name`. Trimmed, capped at 16 characters, falls back to `id` if empty. |
| `run` | no | Defaults to `./run`. Relative to the extension directory, no `..`, no absolute or `~` paths. |
| `requires` | no | Interpreters the extension needs. Checked at install time by **running** each one, not by resolving it. |
| `config` | no | Environment keys to pass through. Each must match `^STACKNUDGE_EXT_[A-Z0-9_]+$`. See [Configuration](#configuration). |
| `refresh.onOpen` | no | Default `true`. Fetch when the tab is opened. |
| `refresh.intervalSeconds` | no | Default off. Floored at 5 — every tick is a process spawn. |
| `refresh.whileFocusedOnly` | no | Default `true`. Only poll while your tab is the one on screen. Set `false` to keep polling while the tab is hidden; such an extension is also first run on the first tick after launch, without waiting for its tab to be opened. |
| `glance` | no | Default `false`. Let the widget, and the menu bar if the user turns it on, show your header badge while it is urgent. See [The widget](#the-widget). |
| `handshakeSeconds` | no | Service mode only. How long the host waits for `ready` after `hello`. Default 10, raised to at least 10 and capped at 120. Ask for more only if `run` does slow work first, such as compiling. |
| `debug` | no | Entries for the app's Debug menu, a list of `{"id", "label"}`. See [Debug menu entries](#debug-menu-entries). |
| `surfaces` | no | Default `["tab"]`. `["settings"]` means no tab, only its page under Settings → Extensions. See [Where it appears](#where-it-appears). |

A manifest that fails any of these is **refused**, and the reason is reported —
it does not silently produce a missing tab.

> **Service mode.** A manifest with `"schema": 2` may also declare
> `"mode": "service"` and a `capabilities` list, which makes `run` a
> long-running process the host supervises and talks to over stdin and stdout,
> instead of a one-shot script. What it may be granted depends on its
> [tier](#tiers), and the protocol is in
> [docs/design/service-extensions.md](design/service-extensions.md). `away` is
> the reference: see [Away](#away-the-reference-service-extension). A view
> extension can ignore all of this and keep saying `"schema": 1`.

## Configuration

A `config` entry may be a bare key name, or an object describing it:

```json
"config": [
  "STACKNUDGE_EXT_DERBY_TRACE",
  {
    "key": "STACKNUDGE_EXT_DERBY_ORG",
    "label": "Organisation",
    "help": "Whose races to show. Ask whoever runs your league.",
    "placeholder": "stackone"
  }
]
```

Both forms declare the same thing — a key the host will pass to your script.
The object form adds what your page under **Settings → Extensions** needs to
render a labelled row for it rather than a raw environment variable name.
Without a `label` the field is titled by the key with its namespace stripped,
so a bare string still gets a usable form.

One list rather than two: a parallel array describing the keys would drift from
the list of keys actually passed, and what you would get is a form field for a
key nobody reads, or a key nobody can set.

A key must match `^STACKNUDGE_EXT_[A-Z0-9_]+$` — the whole name, not just the
prefix. Keys are written into `~/.stack-nudge/config` as `KEY=value` lines, so
a key is text that lands in a file: one containing a newline would write a
second, unrelated assignment, and one containing `=` would be read as setting
something else.

Values are stored in that same file, so the form refuses a value containing a
line break. A value naming a
URL scheme must name `https`. Clearing a field removes the key rather than
writing an empty one, which matters because a declared-but-unset key is
**omitted** from your environment rather than passed empty — so `[ -z "$KEY" ]`
and "the variable isn't there" are the same case, and you only have to handle
one of them.

### Typed keys

The object form may also say what kind of value a key holds, with `type`. Every
installed extension has a [page under Settings → Extensions](#where-it-appears),
and each type is drawn there as the matching control.

| `type` | Holds | Settings draws |
|---|---|---|
| `text` (default) | anything the config file can hold, as today | a row whose `⏎` turns it into a field: `⏎` saves, `Esc` (or `⌫` when empty) puts it back |
| `toggle` | `"true"` or `"false"` | an on/off row: `Space` or `⏎` flips it |
| `choice` | one of `options: [{"value": "…", "label": "…"}]` | a picker |
| `number` | one of `options: [15, 30, 60]`, with an optional `"unit": "seconds"` | a picker, labelled "15 s", "2 min" with the unit |
| `dynamic` | one of the values your running service offers (a `choices` message, below) | a picker over what you last offered, plus the saved value |

An optional `default` (`30`, `true`, or a string) is what the row shows while
the key is unset; your extension still decides what an unset key means.
Without one, a picker's first entry is "Default" (or "Not set" for `dynamic`),
which removes the key. A picker writes nothing while you step through it, only
when it settles, so your extension hears one change. Option values must be
storable as one line of the config file, exactly as given: no CR or LF anywhere
(not even at the ends, where a trim might otherwise hide one), no other line or
paragraph separator (NEL, U+2028, U+2029, vertical tab, form feed), no NUL or
other control character, no surrounding spaces, and at most 256 characters,
with at most 64 options. The same rule is applied to a manifest's options, to a
`choices` message, when a value is saved, and by the config writer itself. An unknown `type` or `unit`, missing or repeated options, or a
`default` that isn't one of the options is refused with the key named.

`dynamic` is for a service extension: it sends what may be picked as

```json
{"type": "choices", "key": "STACKNUDGE_EXT_AWAY_PHONE",
 "options": [{"value": "Alex's Pixel", "label": "Alex's Pixel · −70 dBm"}]}
```

whenever the list changes. The host keeps it only for a key the manifest
declared as `dynamic`, refuses the whole message for more than 64 options or
for any value or label that breaks the rule above (so leave out an entry you
can't tidy rather than sending it), and keeps the last list while the process restarts. The saved
value is always shown, even when it isn't on offer right now. Older hosts
ignore the message, like any type they don't know.

The object form is a **manifest** field, not an index field. The published
`extensions-index.json` carries key *names* only, whichever form the manifest
used — deliberately, because the index is a wire format read by binaries of
every version: the app fetches it from `/releases/latest`, so an old host reads
the *newest* index. Your page never needs the metadata there, since it
renders for an extension that is already installed and reads that extension's
own manifest.

## The environment

Your script gets exactly this, and nothing else:

```
PATH                    a minimal system PATH
HOME
STACKNUDGE_EXT_ID       your id
STACKNUDGE_EXT_SCHEMA   the document schema this host speaks
                        + any STACKNUDGE_EXT_* keys you declared in `config`
```

The environment **replaces** the app's rather than extending it, so you cannot
depend on something you did not declare and then break when the app is launched
from launchd. A declared key that is unset is omitted rather than passed empty.

`STACKNUDGE_EXT_` is the whole namespace you may name. The app's own settings live
under `STACKNUDGE_` and include secrets — a bare prefix was not a filter, so a
separate namespace makes them unnameable rather than merely discouraged.

Your working directory is your own extension directory. stdout is the document;
**stderr is discarded**, so it is safe to use for your own debugging noise.

Budget: **12 seconds** per invocation, and at most **8 MB** of stdout. Output past
the ceiling is read and discarded, and the result is marked incomplete.

## The view document

One JSON object on stdout. Every field except `schema` is optional.

```json
{
  "schema": 1,
  "state": "ok",
  "header": {
    "title": "StackOne Token League",
    "badge": { "text": "LIVE", "tone": "success" },
    "trailing": "5h44m"
  },
  "rows": [
    {
      "id": "h1",
      "lead": "1",
      "title": "black & white",
      "subtitle": "Yashika",
      "value": "14.5M",
      "footnote": "36K/15m · Premier Division",
      "track": { "fill": 0.52, "ghost": 0.60, "tint": "#7FD1B9" },
      "ornament": {
        "kind": "sprite", "fps": 7, "anchor": "fill-edge",
        "palette": { "H": "#FFFFFF", "M": "#202020" },
        "frames": [["...HHHH.", "..MHHHHH"], ["...HHHH.", "..MHHHHH"]]
      },
      "actions": [{ "id": "open", "label": "Open", "key": "return" }]
    }
  ],
  "actions": [{ "id": "refresh", "label": "Sync now", "key": "r" }]
}
```

### The primitives are deliberately generic

The host renders these without knowing what any of them mean. **"A grid of
coloured cells" is a primitive; "a horse" is not** — which is what lets a
pixel-art sprite survive the process boundary without the host knowing anything
about racing.

### `state`

`ok` | `empty` | `error`, with an optional `message`. This is how you report your
own failures rather than having the host guess.

An `empty` or `error` document shows its message instead of the list. `ok` with no
rows shows a placeholder too, so you do not have to get the distinction right to
avoid a blank pane.

> **Known limitation:** `error` and `empty` currently *replace* the list, so
> "degraded, but here is what I got" is not yet expressible. Send `ok` with a
> `header.badge` if you want to show partial data with a warning.

### `header`

`title` is required if you send a header at all; `badge.tone` is one of
`neutral` (default), `success`, `warning`, `danger`; `trailing` is rendered
monospaced and is a good place for a countdown.

#### The widget

With `"glance": true` in your manifest, the widget shows your header badge —
your tab label, the badge text and `trailing` — as a small chip while the
badge's tone is `warning` or `danger`, and nothing otherwise. Clicking it opens
your tab without leaving widget mode. There is room for one chip: the most
severe wins, first in tab order among equals, and a `+N` counts the rest.

It is the same badge your tab shows, so there is nothing new to send, but keep
it short. The pill is narrow and its session headline comes first: when the
chip doesn't fit it drops your label, then `trailing`, then the badge text,
leaving a dot in the badge's colour. The tooltip always has all of it.

A glance only stays current while you are polled, so it pairs with
`whileFocusedOnly: false`. If two of your intervals pass without a successful
refresh, whether your script is failing or nothing is polling it, the chip dims
and drops `trailing`: a countdown that has stopped is wrong. Hosts that predate
the field ignore it.

If you also have a tab, the same flag gives your Settings page a **Show in menu
bar** switch, off by default. With it on, the same badge shows beside the menu bar
icon under the same rules, so there is nothing to declare or send for it. Keep
`badge.text` short: past 24 characters in all, including the `+1` shown when
another badge is waiting, the menu bar drops your name, then `trailing`, then
clips the text.

### `rows`

`id` and `title` are required — one addresses the row, the other is the only thing
guaranteed to be drawn. Everything else degrades.

Row ids must be unique; duplicates are dropped. A row missing `id` or `title` is
dropped **on its own**, without costing the rest of the list.

### `track`

A bar, with an optional paler bar behind it.

- `fill` — 0…1, clamped.
- `ghost` — 0…1, drawn behind `fill`. Useful for "expected by now" against
  "actual", which is where it came from.
- `tint` — `#RGB` or `#RRGGBB`. Anything else falls back to the accent colour.

Tints are **clamped toward legibility** against the viewer's current appearance,
so a `#FFFFFF` bar is not invisible in light mode. Hue is preserved.

### `ornament`

An animated pixel grid, drawn on the row's track band. A row may carry several —
send `ornaments` as a list instead, or alongside `ornament`, which reads first.
Up to 4; they draw in the order written, so the last one is on top.

Two are what a race needs: a still chequered post anchored `trailing`, which
stays at the end of the track, and the runner anchored `fill-edge`, which rides
the head of the fill. One `ornament` could only ever be one of them.


- `kind` — only `"sprite"` today. An unknown kind is dropped rather than guessed at.
- `fps` — `0` or absent means a still image. Capped at 30.
- `anchor` — `fill-edge` (default, rides the head of the fill), `leading`, `trailing`.
- `palette` — single-character key → colour. `.` is always transparent.
- `frames` — array of frames; each frame is an array of row strings.

Caps: 32 frames, 24 rows, 64 columns. Ragged frames are fine — the sprite is sized
from the largest across all frames so it does not resize mid-animation.

### `actions`

Document-level actions apply to the whole pane; row-level actions apply to their
row, and take precedence when that row is selected.

When an action fires, your script is run again with arguments:

```
run --action refresh
run --action open --row h1
```

Print a fresh document in response. **Your script stays stateless between
invocations** — anything you need to remember, store it yourself under your own
directory.

Only one invocation runs at a time per extension; presses while one is in flight
are ignored rather than queued.

A service extension isn't run again. Its running process is sent the same
press as a line, `{"type": "action", "id": "open", "row": "h1"}`, and answers
with a new `document` if what it shows has changed. A press while it's starting
or restarting, or before a restarted process has sent its first document, sends
nothing. See the design note's
[Protocol](design/service-extensions.md#protocol).

#### Key bindings are requested, not granted

`key` may be a single ASCII letter or digit, or `"return"`. Everything else is
ignored — `Esc`, the arrow keys and every `⌘` combination belong to the panel.

> **Known limitation:** the pane is keyboard-driven and renders no action buttons,
> so an action whose key was refused (or that has no `key` at all) is currently
> unreachable. Give every action a valid `key` until that changes.

## Failures

The host distinguishes three, because they mean different things:

| | When | What the user sees |
|---|---|---|
| **missing** | script gone or not executable | a broken installation |
| **transient** | timeout, non-zero exit, killed by a signal, output cut off | the last good document, marked as older |
| **malformed** | output did not parse | your bug, surfaced as yours |

A non-zero exit is transient **even when stdout parsed**, because a script that
failed halfway may have printed a partial document.

## Versioning

The host refuses any `schema` it does not speak, rather than guessing. A refused
extension is listed in **Settings → Extensions** with the reason, so
"needs manifest schema 3; this version reads up to 2" reaches the person who can act on
it rather than only the log. Read
`STACKNUDGE_EXT_SCHEMA` to find out what this host can read before you print.

**Additive fields are the only compatible change.** Unknown fields are ignored, so
a new field is invisible to an older host — which also means a field that
*restricts* behaviour cannot be added safely without a schema bump.

## Publishing one

The app's own extensions live in `extensions/<id>/` in
[StackOneHQ/stack-nudge-extensions-marketplace](https://github.com/StackOneHQ/stack-nudge-extensions-marketplace), which releases them separately from the app: a merge there that changes an
extension publishes a new catalogue, and installed copies are offered the update
without waiting for an app release. Open a PR there; CI validates it on every
push. The marketplace is made from
[StackOneHQ/stack-nudge-extensions-template](https://github.com/StackOneHQ/stack-nudge-extensions-template),
which is how to start a catalogue of your own (see [Other catalogues](#other-catalogues)).

```
extensions/
    derby/
        manifest.json
        run
        test_derby.py
    system/
        manifest.json
        run
```

Tests are optional but encouraged, and they ship inside the package on purpose:
`derby` is what somebody reads when writing their own, and "how do I test one of
these?" is a question the reference should answer. Any `extensions/*/test_*.py`
is run by CI and by `pnpm check` there; a suite that discovers zero tests is
a failure rather than a pass.

`scripts/package-extensions.sh validate`, in the marketplace and in every catalogue made from
the template, is what CI runs, and you can run it yourself. It refuses:

- a manifest that doesn't parse, or whose `id` disagrees with the directory name
- an `id` outside `^[a-z0-9][a-z0-9-]{0,31}$`, or a `schema` that isn't 1 or 2
  (and `"mode": "service"` on anything but 2)
- a `run` path that is absolute or contains `..`
- a `run` file that is missing, not a regular file, or not executable
- **any symlink or non-regular file anywhere in the package**

That last one is not redundant with the `run` checks, and it is the reason the
whole script exists. An extension declaring `"run": "vendor/tool"` where `vendor`
is a symlink to `/usr/bin` passes every check on the run path itself — the file
exists, is regular, is executable, and is not itself a symlink, because its
*parent* is. Only walking the tree catches it, and that is exactly the manifest a
reviewer would read as in-package.

A shell `run` should pass shellcheck at `severity: warning`. Run it before
opening the PR; the marketplace's checks don't lint extension scripts.

### What a release publishes

```
extension-derby-1.0.0.tar.gz
extension-derby-1.0.0.tar.gz.sha256      <- "<hash>  <basename>"
extension-system-1.1.1.tar.gz
extension-system-1.1.1.tar.gz.sha256
extensions-index.json
```

The `extension-` prefix is not decoration. Every app release carries a copy of
the marketplace's latest catalogue for hosts that predate it, so extensions share
a release with the app, and the updater picks its own download by name: without the namespace an
extension called `stack-nudge` would be offered to the updater as an app build.

Each index entry carries what the browser needs before anything is downloaded:
the id, name, version, description, asset and its sha256, `requires`, config
key names, the reviewed `tier`, and the manifest's `mode` and `capabilities`,
so the install confirmation can say what this extension asks for (only a
service is said to run in the background or ask for anything). These are
additive, and older hosts ignore them; a host reading an index without them
says only that the extension gets more access than a tab. Installing refuses a
package whose manifest's mode or capabilities differ from its index entry: the
user confirmed what the entry described.

The index is attached to each of the marketplace's releases, and copied, with
the packages, onto each app release for hosts that read their catalogue from the
app's own release. An app release fails rather than ship without that copy, since
those hosts can't read any catalogue without it.

### Other catalogues

A team can publish its own extensions from another repository, a private one
included, and have them show up in the browser next to these. The repository
publishes exactly what the marketplace does, and the simplest way is to make it
from [StackOneHQ/stack-nudge-extensions-template](https://github.com/StackOneHQ/stack-nudge-extensions-template),
whose release workflow attaches the index, the packages and their sidecars to
its latest release. Then
each person who wants it adds the repository under **Settings → Extensions →
Other catalogues**, which writes it to `~/.stack-nudge/config`:

```
STACKNUDGE_EXTENSIONS_SOURCES=StackOneHQ/stack-nudge-internal-marketplace
```

Comma separated, as `owner/repo`, or a folder on this Mac (see
[A catalogue in a folder](#a-catalogue-in-a-folder)). The page also says when each one last synced
and why one couldn't be read. The app's own catalogue is always read first,
and an id it lists can't be taken by another source: the first source to list
an id keeps it. Once installed, an extension belongs to the source it came
from: only that source's listing re-checks its tier or offers it an update,
and another source listing the same id can't be installed over it until it's
removed. Rows from another source show its name in the browser, and a source
that couldn't be read is named at the top of the list with the reason, while
the rest still load.

A private repository is read with a GitHub token: the one stack-nudge holds from
its own GitHub sign-in, then the `gh` CLI's (`gh auth token`), then none, which
is enough for a public one. Tokens are only read when the setting names a
repository. Packages come through the API rather than the browser link, the token
is only ever sent to that repository's own release assets on `api.github.com`,
and it's dropped when GitHub redirects the download to its storage host.
Installing checks everything it checks for the app's own catalogue.

What a source can grant is fixed in the app, not in the setting. The app's own
repository and `StackOneHQ/stack-nudge-internal-marketplace` keep the tiers
their own `tiers.json` gives, because their review is ours. Every other
repository's extensions are held to `view` whatever its index says, other
StackOneHQ repositories included: who owns a repository says nothing about who
can publish its releases. If the setting could raise that, anything able to
write your config could add a repository that grants itself `trusted`, so
adding a catalogue to that list is a change to the app.

### A catalogue in a folder

A source can also be a folder on this Mac, written as a path starting with `/`
or `~/`, with no comma in it (the setting is comma separated). It's for trying
an extension before raising it as a pull request, or for keeping a set of your
own that never gets published. The folder holds what a
release would publish, which is what `package` writes in a catalogue's checkout
(the marketplace, the internal marketplace, or anything made from the template):

```
scripts/package-extensions.sh package          # writes dist/extensions
```

```
STACKNUDGE_EXTENSIONS_SOURCES=~/stackone/stack-nudge-internal-marketplace/dist/extensions,StackOneHQ/stack-nudge-internal-marketplace
```

Point it at the packaged folder, not at the checkout or its `extensions/`. The
app never packages anything itself, so everything `package` refuses (symlinks, a
bad `run` path, a manifest that doesn't parse) stays refused, and a folder with
no `extensions-index.json` says so rather than listing nothing.

It's read as a release is, by file name: only plain files directly in the folder
count, and a symlink is skipped. Installing checks everything it checks for a
download, the `.sha256` sidecar included, then copies the extension into
`~/.stack-nudge/extensions/<id>/` like any other. It runs from there, not from
the folder or the checkout.

A folder's extensions are held to `view`, always. Anything running as you can
write to the folder, so nothing vouches for its index's tiers. To try a higher
tier, set `STACKNUDGE_EXTENSIONS_LOCAL_TIERS=true` (see [Tiers](#tiers)) and
write the tier by hand.

Nothing watches the folder. Package again with a higher version and the browser
offers the update the next time it loads the catalogue (`⌘R` there). A change
that keeps the version needs the extension removed and installed again.

Ids go to the first source that lists them, as for any other source. The app's
own catalogue is always first, so to try a change to one of its extensions, give
your copy another id, or remove the installed one (`⌘⌫` in the browser) and then
copy its directory into `~/.stack-nudge/extensions/<id>` by hand. Remove it first:
a tier is recorded per id, so a copy put over an installed extension runs at that
extension's tier, unreviewed. Removed first, the copy starts at `view`. Among the
other catalogues the setting's order decides, so list the folder before
`StackOneHQ/stack-nudge-internal-marketplace` to try a change to one of its
extensions, and remove the copy installed from there first.

### Tiers

A tier is how far the app trusts an extension: `view`, `service` or `trusted`.
The manifest says what an extension asks for; the tier says what it can have.
A service extension needs at least `service`, which also covers `session:focus`
(bring a session's terminal forward) and `panel:open` (show the panel on the
`usage`, `events` or `sessions` tab, or Settings → Integrations as
`settings/integrations`, landing on the GitHub activity toggle). `trusted` adds signals, `event:usage`, `event:github`
(your open PRs, while GitHub activity is on), `session:deliver`, and the hardware
capabilities `bluetooth` and `localnetwork` (Bonjour and connections to other Macs
on the network, under the `_stacknudge._tcp` type the app declares). Those two are
declarations for review and the install prompt, not gates: an extension's process
runs on the app's macOS permissions whether it declared them or not.
`session:focus` and `panel:open` also need **Settings → Extensions →
Let extensions control StackNudge** (`STACKNUDGE_EXTENSION_ACTIONS`, off by
default); while it is off both commands are refused and logged. The full table
is in the design note, under "Privilege tiers".

The tier is the reviewers' call, not the extension's, so it lives outside the
package, in the catalogue's `extensions/tiers.json`:

```json
{ "away": "trusted" }
```

Anything not listed is `view`. Validation refuses a `tiers.json` naming an
extension that doesn't exist or a tier that isn't one of the three, and an
extension asking for something its tier can't grant: a service at `view`, or
`bluetooth` at `service`.

The packager folds it into each index entry as `"tier"`. Hosts that predate
tiers ignore the field. A newer host records it in
`~/.stack-nudge/extensions/.tiers.json` when it installs from the index, with
the catalogue it came from in `.sources.json` beside it, and re-checks the
record whenever it loads the catalogue: the first time Settings or the
extensions browser opens in each launch, on the browser's ⌘R or Try again, and
in the background a minute after launch and then hourly. A background check
that can't read a catalogue keeps what the last one read.
Each tier is checked against the catalogue the extension came from. It can go
down to what that catalogue's index now says, and drops to `view` if that
catalogue stops listing the extension, but it never goes up without an install
or an update. While another catalogue can't be read, an extension from it keeps
its tier, since it may only be missing because its source didn't answer.
Nothing else waits on that catalogue, so a mistyped source can't hold up a
withdrawal from any other. A change found then reloads the extensions straight
away, so a demoted service restarts with its smaller grant (or stops, below
`service`). Until the catalogue loads, the recorded tier stands. Removing an
extension forgets its tier and its source.

An install from an extra catalogue made before hosts recorded sources has a
tier and no source, so it reads as the app's own and no catalogue offers it an
update. When the catalogue loads, such an extension is given the source that
must have been its own: the app's catalogue doesn't list it and exactly one
extra catalogue does. One with no tier was put there by hand and is left alone,
as is one that two catalogues list.

**For developing an extension** that no release's index lists yet, set
`STACKNUDGE_EXTENSIONS_LOCAL_TIERS=true` in `~/.stack-nudge/config`. The host
then never re-checks `.tiers.json` against the index, so a tier you write there
by hand stays (installing from the index still records the index's tier). It's
a testing setting, not a way to ship: like the file itself, anything running as
you could set it, so it rests on review the same way the file does.

### What installing checks

In this order, and each step refuses before the next one runs:

1. `requires` — each interpreter is **executed**, because `command -v python3`
   succeeds on the Command Line Tools stub and then fails the moment anything runs.
   It is looked up on the same `PATH` the extension runs with
   (`/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin`), so the check
   runs the interpreter the extension will get. One that is found but fails, or
   doesn't answer within 5 s, is reported with its path ("/usr/bin/python3 won't
   run") rather than as missing, which usually means a broken Xcode or Command
   Line Tools install. The exception is a `/usr/bin` stub on a Mac with no
   developer tools selected (`xcode-select -p` fails): that only offers to
   install them, so it reads as missing ("Needs python3")
2. the payload is verified against its `.sha256` sidecar — **a missing sidecar is
   fatal**, never a soft pass
3. the sidecar must also agree with the index; the index naming the asset *and*
   carrying its hash proves nothing on its own
4. the archive is listed and inspected before it is extracted — absolute paths,
   any `..` component, anything outside the extension's own directory, and any
   symlink or special file are all refused
5. the unpacked `manifest.json` is validated with the same parser the runtime
   uses, before anything is moved into place

## Where it appears

```json
{ "surfaces": ["settings"] }
```

Every installed extension is listed under **Settings → Extensions**, one row
each: its name, its `description` (keep it to one line, it's all the row has
room for), and a short status on the right. A pending update says "Update x.y";
otherwise a service says what it's doing (Running, Starting, Broken, Stopped,
or Present / Away for the one holding `presence`), and a view says "Tab ⌘N"
when it has a tab. While any update is pending, an **Extension update** row
also sits above every Settings category, with a dot on the Settings tab.
Below the list, **Browse extensions** opens the catalogue,
where every install and update takes two presses of `⏎`: the first says what it
is, and for anything that gets more than a tab, what it asks for.

`→` or `⏎` on a row opens the extension's own page, and `←` goes back to the
list. Top to bottom it shows:

- a one-line status from your latest document (the header badge, then the
  first row's title and value), as a readout, not a row;
- one row per config key, as its [type](#typed-keys) draws it. The keys are
  every Settings page's: `Space` or `⏎` flips a toggle, starts and settles a
  picker, or turns a text row into a field; `←` / `→` step a picker only once
  it's started;
- the app's own **Lock screen when away** row, on the page of whichever
  extension holds `presence`. Should the holder have no page (it failed to
  load, say), the row sits on the Extensions list instead, so the toggle
  exists whenever something can lock the screen;
- **Let extensions control StackNudge**, on the page of an extension that declares
  `session:focus` or `panel:open`, as well as on the Extensions list;
- read-only lines saying what it was **allowed** (its granted capabilities, in
  plain words: "Bluetooth", "Lock the Mac when you're away") and, when it also
  has a tab, "Also a tab · ⌘3";
- **Update to x.y**, only when there is one, and **Remove**. Remove takes `⌘⌫`
  (not `⏎`, since it has no confirmation), which also removes from the
  extension's row on the list; nowhere else binds it.

So `surfaces` only decides about the tab. `["tab"]`, the default, gives one as
described above; `["settings"]` means no tab, no `⌘1`…`⌘9` slot and no widget
chip, just the page, which suits something you set and forget; `["tab",
"settings"]` is the same as `["tab"]` today. A view extension without a tab is
fetched when its page is opened, since there is no tab whose opening would do
that.

Any tier may use it, since it grants nothing. It's a manifest field, so older
hosts ignore it and show a tab, which still works. An unknown surface, or an
empty list, is refused.

## Tools and events for AI agents

A service extension can offer tools and event types to MCP clients (Claude
Code, Codex, Claude Desktop) through stack-nudge's own MCP server
([design](design/local-mcp.md)). It asks for the `mcp` capability, which needs
the `service` tier, and declares what it offers in the manifest:

```json
"capabilities": ["mcp"],
"mcp": {
  "tools": [{"name": "open_issues", "description": "Issues waiting on a reply.",
             "inputSchema": {"type": "object", "properties": {"limit": {"type": "integer"}}}}],
  "events": [{"name": "sla_breach", "description": "An issue is about to breach its SLA.",
              "filters": {"team": "Only issues for this team."},
              "payloadSchema": {"type": "object", "properties": {"issue": {"type": "string"}}}}]
}
```

Names are lowercase letters, digits and `_`, at most 16 of each, and clients
see them under the extension's id: `pylon.open_issues`, `pylon.sla_breach`.
They're offered only while the service is running, and clients are told when
they come and go.

A call arrives on stdin, with the caller as stack-nudge saw it. `sessionId` and
`pid` are present only when they name a session stack-nudge can see running,
never because a model said so:

```json
{"type": "mcp.call", "id": 7, "tool": "open_issues", "arguments": {"limit": 5},
 "caller": {"client": "Claude Code", "sessionId": "...", "pid": 4242}}
```

Answer with the same `id` within 30 seconds, with a string or an object, and
`isError` when it failed:

```json
{"type": "mcp.result", "id": 7, "result": {"open": 3}}
```

An occurrence of a declared event type is one line; `eventId` is optional and
should be the upstream's own id when there is one. Its `data` is shown to a
model as it is, so keep it to what identifies the thing: an id, a title, a
link.

```json
{"type": "mcp.event", "name": "sla_breach", "data": {"issue": "P-123"}, "eventId": "pylon-p123-sla"}
```

`event:settings` (also `service` tier) delivers
`{"type": "event", "name": "settings", "key": "...", "value": "...", "by": "..."}`
whenever a setting changes, from Settings or an MCP client.

## Passing notes into agent sessions

A `trusted` extension with `session:deliver` can have the app write a note into
a running Claude Code session, which starts a turn with it. It needs `feed` for
the row the user presses and `event:session` for the sessions' handles as
well. The user always
asks for it: the extension posts a feed event that names the session, by the
handle `event:session` gave it, with an action.

```json
{"type": "feed", "event": {"title": "Note from Sam", "message": "Schema change", "key": "note-1",
  "session": "claude-4120", "action": {"id": "deliver", "label": "Pass on"}}}
```

The row says which session in the app's own words. `⏎` on it sends the action
as usual, and allows one delivery into that session for two minutes. The
extension then asks for it:

```json
{"type": "deliver", "id": "d-17", "feed": "note-1", "session": "claude-4120",
 "note": {"title": "Schema change", "body": "We renamed the column.", "from": "Sam",
          "account": "sam@example.com", "mac": "Sam's MacBook", "project": "api",
          "fromSession": "claude-88", "scanWarning": "…",
          "reply": {"tool": "reply", "to": "rec-91", "key": "f3a9…"}}}
```

and gets one answer, `{"type": "delivered", "id": "d-17"}` or
`{"type": "refused", "id": "d-17", "reason": "That session has ended."}`.

`title` and `from` are required; `title` is up to 256 characters, `body` up to
16 KB, the rest up to 256 characters each. The app writes the frame around
them: who it's from, that it's a teammate's note and not the user's
instructions, the title and project on lines of their own, and the body
between two lines marked with a random fence. Everything but the body is
collapsed to one line. `reply` adds a line telling the session to call
`<id>.<tool>` with `to` and `key`; the tool has to be one of the extension's
own (which takes `mcp` as well), and the key 16 to 64 letters and digits. Mint
a fresh key for each delivery and accept a reply only with it: the `caller` on
an `mcp.call` says which session claims to be calling, and only the key
proves it.

It's refused when the user didn't press `⏎` on that event for that session in
the last two minutes, the session has ended, isn't Claude Code or can't take
notes, the note doesn't fit, or the session has had 6 notes in the last
minute. Each note that reaches the session leaves a line in Events.

### Links

A link lets notes into one session for a while without a press each, for a
back-and-forth between two agents. The user opens it the same way, on a feed
event that names the session, with the action id `link`:

```json
{"type": "feed", "event": {"title": "Link with Sam's api session", "key": "link-1",
  "session": "claude-4120", "action": {"id": "link", "label": "Link"}}}
```

`⏎` on it opens the link, keyed by the event's key, into that session, and
sends the action as usual. Then a `deliver` can name the link instead of a
feed event, as many times as it likes:

```json
{"type": "deliver", "id": "d-18", "link": "link-1", "session": "claude-4120", "note": {…}}
```

Everything else is checked as for a press, the six a minute included. The
frame also tells the session it's linked and until when, and the line in
Events says the note came through a link. What a note is doesn't change: it's
still information, not instructions.

A link ends at the first of:

- `⏎` on an event of the extension's with the action id `unlink` and the
  link's key. The app ends the link before it sends the action, so it doesn't
  wait on the extension.
- `{"type": "unlink", "link": "link-1"}` from the extension, when the other
  side ended it.
- 4 hours after it opened, or 30 minutes with no note through it. The
  extension keeps its own idle time for notes going the other way, since the
  app only sees the ones coming in.
- the session ending, or another session taking its pid
- the extension stopping or restarting

A `deliver` through a link that has ended is refused with "That link isn't
open." Pressing `link` on the same key again opens it afresh.

## Debug menu entries

Holding `⌥` while the menu bar icon's menu is open shows a **Debug** submenu.
An extension can add entries to it, under its name, to make something happen
on demand that would otherwise take waiting: Meetings posts a meeting reminder.

```json
"debug": [
  { "id": "preview:soon:10", "label": "Starts in 10 min" },
  { "id": "preview:start", "label": "Starting now" }
]
```

Choosing an entry sends its `id` the way a key press sends an action: a
service gets `{"type": "action", "id": "preview:start"}` on stdin, with no
`row`, and a view is run with `run --action preview:start`. A service's entries
show only while it is running.

At most 8 entries. An `id` is 1 to 64 of `A-Z a-z 0-9 - _ . :` and appears
once; a `label` is 1 to 40 characters. A manifest that breaks these is refused,
like any other field. Hosts that predate the field ignore it.

## Away, the reference service extension

`extensions/away` in StackOneHQ/stack-nudge-extensions-marketplace notices when you walk away from the Mac with your phone, and
sets the app's `presence` signal. It is the one to read when writing a service:

- **`manifest.json`** asks for `bluetooth` and `signal:presence`, both
  `trusted`, appears in Settings rather than as a tab (`"surfaces":
  ["settings"]`), and declares three typed config keys: the phone (`dynamic`,
  offered from the paired devices it hears), how long the Mac must be idle and
  how long the phone must be silent (both `number`, in seconds).
- **`run`** is a launcher. It builds `away.swift` with `swiftc -O` into `.build/`
  inside the extension's own directory when the binary is missing or older than
  the source, then `exec`s it. If `swiftc` is missing it says why on stderr and
  exits non-zero, so the host marks it broken instead of waiting on a process
  that will never answer.
- **`away.swift`** is the whole program, in one file. It answers `hello` with
  `ready`, `ping` with `pong`, re-reads `config`, exits on `stop` or when stdin
  closes, and skips types it doesn't know. stdin is read on a background thread
  and handled on main, where CoreBluetooth runs. stdout carries protocol lines
  and nothing else.
- **It sets a signal only when it changes**, and sends a `document` (which
  becomes its page's status line) and the phone `choices` at most
  every 2 s, only when what they say has changed.
- **It never acts on its own conclusion.** It says "away"; the app decides
  whether to lock the screen (the "Lock screen when away" row the app adds to
  the page of whichever extension holds presence), so turning that off is an app
  setting and a crashed extension, reset to `present`, can't leave anything
  locked.
- **`test_away.py`** builds it, runs `away --self-test` (recorded advertisement
  timings replayed through the rule) and checks the line protocol without
  starting a scan. The Swift parts are skipped off macOS.

Why it compiles on first run rather than shipping a binary: nothing opaque goes
into the repository or the release, and what the reviewer reads is what runs.
The Command Line Tools that provide `swiftc` are already on any Mac that runs a
coding agent, since `git` needs them, and `requires: ["swiftc"]` checks for them
at install. The cost is the first start after an install or update: about 3 s when
the compiler's module cache is warm, but 15 s or more when it is cold. That is
past the host's usual 10 s for `ready`, so the manifest asks for a 90 s
`handshakeSeconds`.

## Trust

Out-of-process buys **crash and hang containment**: a wedged or crashing extension
costs its own tab, not the app. It is not isolation. The script runs as you, and
macOS may attribute a child's TCC access to the responsible parent — so an
extension can plausibly reach permissions the app has already been granted, and do
things you would normally be prompted for.

The control is curation. An extension PR is reviewed as code. Two things a
reviewer should check that are easy to miss:

- **`run` and every path in the package.** Containment is enforced on resolved
  paths, but a symlink in a tarball is how a manifest tells a reviewer one thing
  and does another.
- **Declared `config` keys.** They are restricted to the `STACKNUDGE_EXT_`
  namespace and to a plain environment-variable shape, but that namespace is
  still yours to justify — and a declared key now appears as a
  field in Settings, so it is also a request for the user's attention. An
  extension that asks for five values it could infer is asking for five
  decisions nobody wanted to make.

## Limits, in one place

| | |
|---|---|
| stdout | 8 MB, 12 s |
| rows | 500 |
| actions | 16 per list |
| text fields | 256 characters |
| sprite | 32 frames × 24 rows × 64 columns, 30 fps |
| ornaments | 4 per row |
| tab label | 16 characters |
| poll interval | 5 s minimum |
| service handshake | 10 s, or up to 120 s with `handshakeSeconds` |

Exceeding a cap truncates rather than fails — an over-long title is a formatting
slip, not a reason to blank the pane.
