# ardoise: intent

Ardoise is the control tower of the person's terminal sessions: a native client of Rex that shows every host (this
computer and each other Rex server), their sessions, and the panes of the session shown. Rex owns the shells and keeps
them; Ardoise draws them with libghostty-vt and trame. This folder follows <https://srcmd.org>: it records why the
code has its shape. The plan is [ROADMAP.md](../../ROADMAP.md); the developer's how-to is
[docs/development.md](../../docs/development.md).

## Overview

- Formula on Trame (`ext/trame`, collection `trame`), for Windows, Linux and Apple Silicon macOS 13 or later. Emulation: libghostty-vt (MIT),
  linked statically (`src/vt`).
  The editor opens a source file without running ardoisetool. The root module declares both collections in
  `src/collections.fm` so the language provider can resolve imports and sibling declarations together.
  The binding uses the headers of Trame's pinned Ghostty commit. The archives and the optional Zig
  checkout belong to Ardoise's build directory. The toolkit can come from the read-only Nix store.
- `src/rex`: the Rex client: control calls and events, terminal streams, the transports ([api/protocol.md](api/protocol.md)).
- One connection per host ([features/hosts.md](features/hosts.md)); the window shows one session, of one host, at a time.
- A pane's terminal is the window's own copy: a snapshot, then the bytes, parsed on the stream's thread. Keys are
  encoded in the window and written to Rex ([features/attach.md](features/attach.md)).
- The pieces that more than one program needs import nothing of ardoise, ready to move to the toolkit: `src/vt`,
  `src/termview` ([infrastructure/toolkit-pieces.md](infrastructure/toolkit-pieces.md)).
- Butter smooth and instant start are the first requirements. Each budget has a test ([features/budgets.md](features/budgets.md)).

## Threads

- **Per host**: a worker connects, bootstraps and reconnects; a sender writes the queued calls in order; the control's
  reader takes the replies and the events, and rebuilds the host's model.
- **Per pane shown**: a stream thread reads the data socket and parses into the pane's terminal under its lock, then
  wakes the interface once.
- **Interface**: takes each host's newer model, reads the changed rows of the visible panes and draws. It never waits:
  every call is queued.

The startup worker must obtain Trame's chores pool before preparing DevTools, starting a writer, or opening a window.
If the pool is unavailable, the startup worker releases the launch connection and the app opens no window.
This keeps lazy pool creation off the interface thread. Headless startup does not prepare DevTools.
DevTools is optional. A nil server or a refused asynchronous submission does not prevent the window from opening.
The interface submits that server once with the window. Until Trame reports Ready, the server cannot serve a frame.
After the last build, the interface detaches it with the live main state. The shutdown worker owns the server from
then on and finishes it before stopping chores. A failed window open detaches the unsubmitted server without a state.
The shutdown worker stops the connection producers and finishes DevTools before stopping chores in this case too.

## State machines

- A host's connection: connecting (each endpoint in turn) → ready → lost (tries again, backing off) → ready; refused
  says why ([features/hosts.md](features/hosts.md)).
- A pane in the window: detached → attaching (ticket, stream) → streaming → stream ended (opened again while the pane
  lives) → detached.
- A pane's write lane: idle → in flight → (more typed) in flight again → idle.
- The program's status in a pane (OSC 7501 and 9;4): none → working (progress) → done / blocked / error → none; a
  blocked pane asks for the person's attention until it is shown.

## Subtleties

- The window and Rex must run the same libghostty-vt for snapshots: Rex's terminal stream says its format.
- The window never parses on its interface thread, and never holds the pane's lock while it draws.
- The main window asks Host to apply the selected tab's title after the build. A detached tab or session keeps its
  title in its Trame view. The window step applies that title outside the build.
- Tests run their own Rex server in their own folder, with their own home and a plain sh: never the person's.

On a tag push, publication requires the master CI run for the same commit.
Manual builds run their own checks. The Linux package uses Debian for its glibc baseline.
The macOS workflow tests a signed copy from the disk image against a private Rex session before keeping the artifacts.

The site takes its download version from the changelog. Packaging can still be in progress when master changes.
Keep the current site until Trame verifies all three downloads. Each platform has a signed update manifest.

Keep the release commit and tag local until the maintainer pushes the commit to master.
A signed tag must identify the exact commit that passed master CI and the Apple Silicon installation tests.
Publish all three platforms together so clients never see a stable version with a missing update manifest.
Keep screenshots separate from the disk image. The signer needs only the tested image and its checksum.
Refuse a changed tag or an existing draft to avoid replacing files that clients already trust.

On macOS, the release DMG and its SHA-256 file must agree with the release metadata.
The app has a local signature. Explain the first launch warning before users install it.
Keep the download links in the HTML. A desktop hint can add a shortcut, but every file must remain reachable
without JavaScript. Let mobile and unknown browsers choose instead of guessing their operating system.
Keep Apple's explanation next to the first-launch warning. The signature does not establish notarization.
After a release, rebuild from the current master so a delayed notification cannot restore an older page.

## File Index

- [features/macos.md](features/macos.md): AppKit window, input routing and supported Rex endpoints
- [features/mac-discovery.md](features/mac-discovery.md): how the connection worker finds a running personal Rex server
- [features/mac-transports.md](features/mac-transports.md): WebSocket, Unix socket and SSH connections
- [features/installed-window.md](features/installed-window.md): the packaged Apple Silicon client and its isolated Rex fixture
- [features/sidebar.md](features/sidebar.md): local ordering, pins, filters and Rex session order
- [features/review.md](features/review.md): task states, clocks, notification destinations and tab previews
- [features/global-search.md](features/global-search.md): search cursors and shell command history
- [features/terminal-comfort.md](features/terminal-comfort.md): keyboard targets, local paths, paste and scrollback

- [api/protocol.md](api/protocol.md): Ardoise as a Rex client: the connections, the model from views, block events, the
  write lane
- [features/hosts.md](features/hosts.md): every host in one window: Rex's host list, one connection per host, endpoints,
  the sidebar
- [infrastructure/tower.md](infrastructure/tower.md): Tower's terminals on the shared server, call by call
- [features/attach.md](features/attach.md): the window as a client: its threads, the wake, the early attach, the size
- [data/sessions.md](data/sessions.md): sessions, tabs and panes
- [features/resume.md](features/resume.md): OSC 7577, the tokens, the checks, the trust rules
- [features/budgets.md](features/budgets.md): the budgets of start, latency, smoothness, throughput and resize, their tests
  and their measures
- [features/termview.md](features/termview.md): the terminal view, what it adds to trame:term, its source over trame:vt and its threads
- [features/themes.md](features/themes.md): the default Terminal theme, the Ardoise slate theme, and the calibrated ANSI 16 palette
- [infrastructure/pty.md](infrastructure/pty.md): the pseudo-terminal, Linux without a fork, Windows' ConPTY, the raw drain
- [infrastructure/toolkit-pieces.md](infrastructure/toolkit-pieces.md): the packages built here for the toolkit, their APIs,
  what moves, what Tower changes
