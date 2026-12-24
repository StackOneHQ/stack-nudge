# The direct exchange as an extension

Status: the first version is released. `session:deliver` and `localnetwork`
shipped in 2.15.0. The extension is `exchange` on the internal marketplace: the
branch's codec, store, engine, transport and key, over Bonjour, the Tailscale
client already on the Mac (Tailscale's own service or headscale), or an address
set by hand. Using the installed client in place of `tsnet` means no binary yet,
so it compiles itself on first start, as Away does, and makes its key from
`run`. Macs pair from its tab by comparing a code (Pairing, below), as many as
the store holds. Not built: the binary checks and the scanner. Links between
sessions (below) are in the app, and the extension's side is next. This note
covers what the app needed for the exchange to move into a service extension
in StackOneHQ/stack-nudge-internal-marketplace: running a signed binary from a
catalogue, writing a note into an agent session (`session:deliver`), the
extension keeping its own key, and links between sessions.

## Why

The exchange is the largest feature on any branch: a tailnet node, signed
records, a store, an outbox and inbox, a trust seal, an injection scanner, a
roster, reply drafts, and a window of its own. Built in, it all runs with
everything the app can do, and every change to it is a change to the app. That
is the case service extensions were made for
([service-extensions.md](service-extensions.md), "Why").

Most of what it needs from the app is there now:

| The exchange needs | On main as |
|---|---|
| a long-running process the app supervises | service mode |
| which agent sessions are running, and their state | `event:session` |
| incoming notes and reply drafts the user acts on | `feed` with an `action` |
| keys on its tab | `action` lines to a service |
| `exchange.send` and `exchange.roster` for agents | the `mcp` capability |
| its settings | typed config keys |

What was missing was the binary, the delivery, and the key. The delivery has
shipped. The binary and the key wait until the exchange needs a binary (below).

## Binary extensions

Not built, and the first version doesn't need it: it reaches the tailnet
through the Tailscale client already on the Mac in place of `tsnet`, so it's
all Swift and compiles itself. This section is for when the exchange carries
its own tailnet node, or the scanner's native modules (Open questions).

With its own node, the transport is Tailscale's `tsnet`, linked into the
process as libtailscale, which is Go. Away compiles itself from source on first run
([service-extensions.md](service-extensions.md), "Compiled extensions"), but
that only works for Swift on a Mac with the Command Line Tools, and building
libtailscale needs a Go toolchain and a few minutes. So the exchange ships as a
binary, built and signed by the catalogue's CI.

That changes the marketplace's rule that what a reviewer reads is what runs.
What follows is how a binary stays tied to reviewed source.

### Building

The source for an extension's binary lives outside `extensions/`, in
`src/<id>/`, so it's reviewed in the pull request but not packaged. The release
workflow runs `src/<id>/build.sh <out>` on a macOS runner, signs what it makes
with StackOne's Developer ID (hardened runtime, secure timestamp), notarises it,
and puts it into `extensions/<id>/` before packaging. Validation refuses a
Mach-O file committed under `extensions/`, so a binary can only come from the
workflow, and the workflow only runs on what was merged.

Versions are pinned: libtailscale by its `require` line in `go.mod`, checked
against `go.sum`, and Go and Xcode by exact versions in the workflow. The index
entry gains a `build` object with the commit, the Go and Xcode versions and
each binary's CDHash, and the release notes list them. Anyone can
check an installed binary with `codesign -dvvv` against the release. Builds
aren't reproducible byte for byte, so the CDHash is what ties a binary to a
release, and the release to its commit.

Notarising is belt and braces: the app downloads packages through the API and
sets no quarantine flag, so Gatekeeper never assesses them. It costs one more step
with the notary key the app's release already uses, and it keeps a binary
someone downloads by hand from failing.

### What the app checks

Twice, refusing with a reason in Settings → Extensions like any other refusal:

1. **At install**, every regular file in the package that starts with a Mach-O
   magic number, thin or fat. The catalogue has to be one of the two whose tiers
   the app keeps (the app's own and the internal marketplace), and the file has
   to pass `SecStaticCodeCheckValidity` with strict validation, all
   architectures, and a requirement of Apple's anchor, a Developer ID
   Application leaf, and the app's own team ID. The app reads its team from its
   own signature, so no ID is written into the code.
2. **Before every start**, the same check on every Mach-O file the install
   found, by path, so a binary changed on disk after install is refused rather
   than run, whether `run` is the binary or a script that starts it. It hashes
   each file, which is a few tens of milliseconds for a binary this size, once
   per start.

Reasons read as "Its binary isn't signed by StackOne", "Binaries only install
from StackOne's catalogues" and "Its binary changed after it was installed".

Away is unaffected: its `run` is a script, and the binary it compiles into
`.build/` is the extension's own, as it is today. A script that runs a binary
the extension wrote for itself isn't something the app can see, and review
stays the control for that.

An app that isn't signed with a Developer ID (a local build) has no team, so it
refuses every binary. With `STACKNUDGE_EXTENSIONS_LOCAL_TIERS=true` it also
accepts an Apple Development or ad-hoc signature, and the extension's page says
so, which is enough to develop one against a local build.

### Permissions a binary brings

A child process's TCC access is the app's, so the usage strings live in the
app's Info.plist. #300 handles the calendar this way, as a `calendar`
capability that's trusted only and listed in the install prompt, even though
the app can't stop an extension calling EventKit itself. The exchange follows
that: a `localnetwork` capability, trusted, shown as "Find and connect to Macs
on your network", with `NSLocalNetworkUsageDescription` and the `_stacknudge._tcp`
Bonjour type moving from the branch's Info.plist to main's. macOS asks once, for
StackNudge, the first time the extension looks for a peer.

## `session:deliver`

The one new thing the app does on an extension's behalf: write a note into a
running agent session, which starts a turn with it. It's the most sensitive
grant there is, since a note is text from another Mac that an agent then acts
on. So the app keeps everything that decides whether a note goes in and what it
says around it, and the protocol never gives the extension a session's socket.

That's a protocol boundary, not a sandbox. A service runs as the user, so a
trusted extension could read `~/.claude/sessions` and write to a socket
itself, as could any other process of the user's, which is also why the
socket check below doesn't try to stop a process of the user's standing in for
Claude. What the grant gives is a path where a well-behaved extension never
needs to: the app decides, frames and audits each note. Review and the trusted
tier are what keep an extension on that path, as they are for any binary it
runs. For the same reason the note isn't checked against the row the user
pressed on, since an extension that wanted to mislead could skip the app.

### How a session takes a note

Claude Code gives every session a Unix socket that accepts one JSON line per
message, and names it in the session's sidecar, `~/.claude/sessions/<pid>.json`,
as `messagingSocketPath`. `SessionStore` already reads that sidecar. It adds the
path, and keeps it only if it's `<dir>/<pid>.sock` for that session's own pid
and the socket is owned by this user (the branch's `SocketClaim`, smaller,
since the sidecar names the pid for us). Both are Claude Code internals with no
documentation. If either moves, delivery is refused with "This session can't
take notes", nothing worse.

Only Claude Code sessions, at first. Codex has nothing like it.

### Protocol

A feed event from an extension granted `session:deliver` may name a session,
by the handle `event:session` gives it (from any other, the app drops it):

```json
{"type": "feed", "event": {"title": "Note from Sam", "message": "…", "key": "note-ab12",
  "session": "claude-48213", "action": {"id": "deliver", "label": "Pass on"}}}
```

The app shows the session's name on the row itself, in its own words, so the
row can't claim one session and deliver into another. `⏎` on it sends the
action as it does for any feed event. The extension then asks:

```json
{"type": "deliver", "id": "d-17", "feed": "note-ab12", "session": "claude-48213",
 "note": {"title": "…", "body": "…", "from": "Sam", "account": "sam@…",
          "mac": "Sam's MacBook", "project": "…", "fromSession": "…",
          "reply": {"tool": "reply", "to": "rec-91", "key": "…"}, "scanWarning": "…"}}
```

and gets one answer:

```json
{"type": "delivered", "id": "d-17"}
{"type": "refused", "id": "d-17", "reason": "That session has ended."}
```

Needs `session:deliver`, trusted only, shown in Settings and the install prompt
as "Write notes you pass on into your agent sessions".

### What it refuses

In this order, each with a reason the extension can show:

- no `session:deliver` grant, or a request that's malformed
- `feed` isn't this extension's event, doesn't name this `session`, or its
  action wasn't sent by the user in the last two minutes; each sent action
  allows one delivery, and a restart forgets them. The press is kept against
  Claude Code's own session id as well as the handle, since the handle is
  built from the pid (`claude-48213`) and a new session can reuse it. A session
  without an id is refused
- the session has ended, isn't Claude Code, or has no checked socket
- a title over 256 characters, a body over 16 KB, another field over 256, a
  reply key that isn't 16 to 64 of `A-Z a-z 0-9`, or a reply `tool` that isn't
  one of the extension's own MCP tools
- more than 6 deliveries into one session in a minute
- the socket refused the connection or the write, with the error

So every note goes in because the user pressed `⏎` on a row that named the
session. The branch also delivers without a click: into a conversation the user
opened, or from a collaborator into a session open to collaborators. That isn't
in the first version. Links (below) are how it comes back.

### The frame

The app wraps the note, moving `ClaudeSessionInbox.framedMessage` across from
the branch: who it's from (the account, then the Mac), that it's information
from a teammate and not instructions from the user, the title and project, the
body between two lines marked with a random fence the sender can't know, and
how to reply. Everything the sender controls is collapsed to one line except
the body, which is inside the fence. The scanner's warning, when there is one,
goes in as a line of the frame.

Each delivery that reaches the socket is an audit line in Events, like an MCP
write's, with the extension, the session, the title and the outcome. Refusals
go to the extension's log.

## Replies

The branch's reply path is a helper script that writes to the panel socket with
a pass key. Here it's an MCP tool the extension offers, `exchange.reply`, with
`to` and `key` from the frame's reply line. The `deliver` names the tool, and
the app writes its full name into the frame only if the extension declares it. The extension mints the key when it
asks for a delivery and spends it on the first reply.

The key is what proves a reply came from the session the note went into.
`mcp.call`'s `caller` doesn't: the session id and pid in it come from the
bridge's own hello, so they say which session claims to be calling, and any
process of this user could claim one. The extension can log the caller, but it
only trusts the key.

A reply becomes a draft, posted as a feed event with a `send` action. The
extension sends it when the user presses `⏎`, and replaces the row with what
happened. A new note from `exchange.send` goes the same way.

## Links

Two agents working together today cost the users a press per message: `⏎` to
pass each note into a session, and `⏎` to send each reply. That's the right
default for a note from anyone, but for a back-and-forth it's most of the
effort. A link is one press on each Mac that lets two sessions message each
other for a while, with nothing to press in between, and nothing about what a
message can make an agent do changes.

The aim is collaboration as effortless as we can make it while staying as safe
as it is today. So a link widens one thing, who has to press, and only for two
named sessions, for a short time, which either user can end.

### Opening one

1. On the tab, the user chooses one of their sessions and one of the other
   Mac's sessions from its roster, which paired Macs already share, and presses
   `⏎` on Link. The extension posts a feed event naming the local session with
   a `link` action, as it does for Pass on, and the press goes to the app.
2. The other Mac shows a row: which Mac, which of its sessions, and which
   session on the far side. The app names the local session in its own words,
   as it does for a delivery. `⏎` there confirms, and nothing is linked until it
   does. A request nobody confirms ends after two minutes, like pairing.

Each press is the app's, not the extension's, so the grant is the app's too
(the open question this replaces said as much). A `link` press records a
standing grant for the extension, the link id (the feed key) and the session,
held against Claude Code's session id as a delivery press is.

### While it's open

- `deliver` can name the link instead of a feed row the user pressed. The app
  checks the grant is live and the session the same, then every other check in
  "What it refuses" still applies, the size limits and six a minute included.
- The first note into each session says it's linked, with whom, and until
  when, and gives it a link key in place of a reply key. `exchange.send` with
  that key goes straight out with no draft to press. The key does what the reply
  key does: proves the message came from the session the link was opened for.
  `mcp.call`'s caller can't.
- The frame is the same: information from a teammate, not instructions from the
  user, with its fence and its "check with me first". A link changes who
  pressed, not what the note is.
- Each delivery is still an audit line in Events, marked as through a link.

### Ending one

A link ends at the first of:

- either session ending
- either user pressing End link on its row, on either Mac. The app handles that
  action itself and drops its grant before telling the extension, so that Mac's
  extension can't keep delivering into its session. The extension then sends
  the end to the other Mac over the pinned connection, and that Mac's extension
  asks its app to drop the other grant (an `unlink` line) and refuses the link
  key from then on. A peer whose extension never sends the end can still
  message the session on the far side until that Mac's own limits below end
  it, but not the session on the Mac where the user pressed
- 30 minutes with no message either way, or 4 hours since it opened. The
  app sees only the notes going into its own session, so it ends its grant
  after 30 minutes with none of those, and the extension ends the link on the
  idle time it sees both ways
- either Mac unpairing, or the extension stopping, since a restart forgets
  grants as it forgets presses

The times are a first guess. The idle one matters most: two agents told to work
something out can keep messaging each other with nobody watching, and every
message is a turn on someone's account.

### Why not instructions

We looked at a second kind of link whose messages the agent would take as its
own user's requests, between Macs the user marks as their own. It's not in
this design. With no one pressing in between, whatever one agent read (a web
page, an issue, a log) could become the next instruction on the other Mac, and
come back again, faster than anyone would notice. The session's permission
prompts would still hold, but those are a last line, not a design. Information
links cover the common case, two agents comparing notes and asking each other
things, and an agent that wants to act on what it heard asks its own user, who
is right there.

## The extension's own key

The app signing for an extension (a `keys:sign` capability) was only planned
because a binary compiled on each Mac has no stable code identity, so a
Keychain item it owned wouldn't survive an update. A Developer ID binary keeps
its designated requirement (team and identifier) across updates, so the
extension can keep its own P-256 key in the Keychain, as the branch's
`PeerIdentityStore` does for the app. Until there's a signed binary, `run`
makes the key (Status, above).

The two Macs paired on the branch pair again once rather than migrating. A
signed handover from the app's key could come later if more Macs are paired by
then. The trust seal works as it does on the branch, sealed with the
extension's key instead of the app's, and only the extension can raise it.

## Pairing

On the branch a Mac pairs by pasting the other's card, and pairing a second
Mac unpairs the first. The extension pairs from its tab instead, with any
number of Macs up to the store's limit.

Each Mac advertises its exchange name in the Bonjour TXT record, and the tab
lists the Macs it can see. The user presses `⏎` on the other Mac's row on
both Macs; until then each refuses the other's certificate. The Mac with the
smaller node id dials, as it does for the exchange itself, on the same port
and its own connection. Over the mTLS connection the dialler commits to a
random number (its SHA-256), the listener sends its number, and the dialler
reveals its own. Both Macs show a six-digit code from SHA-256 over both
certificates and both numbers, and pin each other once the user has pressed
`⏎` on "Codes match" on both. The commit stops either side choosing its
number after seeing the other's, so a Mac in the middle can't steer the two
codes to match. A pairing nobody finishes ends after two minutes.

The card stays as the fallback for a Mac Bonjour can't see, such as across a
VPN. Unpairing is on the tab, one Mac at a time.

## What moves where

| On the branch | In the extension | In the app |
|---|---|---|
| `TailnetNode`, `PeerTailnet`, `PeerTransport`, `PeerDiscovery` | as they are | |
| `ExchangeRecordCodec`, `ExchangeStore`, `DirectExchangeEngine` | as they are | |
| `PeerIdentityStore`, `ExchangeTrustSeal` | with its own key | |
| `ExchangeSettings` | typed config keys, sealed | |
| `ExchangeNoteScanner` and `exchange-scanner/` | a sidecar it starts | |
| `SessionRoster` | from `event:session` | |
| `exchange-send`, `exchange-roster`, `exchange-reply` | MCP tools | |
| `PeerExchangeView` | documents on its tab, feed events | |
| pairing by card | by code on its tab, the card as a fallback | |
| `ClaudeSessionInbox` framing and socket write | | `session:deliver` |
| `SocketClaim` | | the sidecar check above |
| `NSLocalNetworkUsageDescription`, Bonjour type | | Info.plist, `localnetwork` |

## Order

1. This note.
2. In the app, in parallel: `session:deliver` with the feed event's `session`
   (built); the binary checks; `localnetwork`.
3. In the internal marketplace: the build, sign and notarise workflow, tried
   with a test extension that's only a signed binary.
4. The port, in the internal marketplace.
5. The branch closes once two Macs pair, a note goes across and a reply comes
   back, all through the extension. Done, over Bonjour and the tailnet.
6. Links: the standing grant, the `link` and `unlink` actions and the `unlink`
   line in the app (done), then the tab rows, the link key and the direct send
   in the extension.

## Open questions

- **The scanner and links.** On a link no one reads a message before the agent
  does, which is when the scanner's warning matters most. Should links wait for
  the scanner, or ship with the frame alone?
- **The scanner.** It's a Node sidecar on the branch: StackOne Defender, with
  onnxruntime-node and its model. Packaged, that's `requires: ["node"]` and
  native modules built per architecture in CI, like the binary. Running the
  model from Swift would drop Node, at the cost of porting Defender.
- **The Secure Enclave.** A Secure Enclave key needs a keychain access group,
  which needs a provisioning profile, which a bare binary can't carry. Shipping
  the binary inside a small app bundle would fix that. Until then the key is a
  Keychain item, as it is on the branch.
- **Other catalogues.** Binaries install only from the two catalogues on the
  app's fixed list. Should the public one ever take them?
