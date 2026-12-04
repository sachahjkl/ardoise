# ardoise: intent

Ardoise is the control tower of the person's terminal sessions: a native client of Rex that shows every host (this
computer and each other Rex server), their sessions, and the panes of the session shown. Rex owns the shells and keeps
them; Ardoise draws them with libghostty-vt and gui_toolkit. This folder follows <https://srcmd.org>: it records why the
code has its shape. The plan is [ROADMAP.md](../../ROADMAP.md); the developer's how-to is
[docs/development.md](../../docs/development.md).

## Overview

- Odin on gui_toolkit (collection `gt`), for Windows and Linux. Emulation: libghostty-vt (MIT), linked statically, built
  from its tag with Zig 0.17.0 pinned (`src/vt`).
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
- Tests run their own Rex server in their own folder, with their own home and a plain sh: never the person's.

## File Index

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
- [features/termview.md](features/termview.md): the terminal view, what it adds to gt:term, its source over gt:vt and its threads
- [features/themes.md](features/themes.md): the default Terminal theme, the Ardoise slate theme, and the calibrated ANSI 16 palette
- [infrastructure/pty.md](infrastructure/pty.md): the pseudo-terminal, Linux without a fork, Windows' ConPTY, the raw drain
- [infrastructure/toolkit-pieces.md](infrastructure/toolkit-pieces.md): the packages built here for the toolkit, their APIs,
  what moves, what Tower changes
- [infrastructure/formula-port.md](infrastructure/formula-port.md): the standalone pure-Formula Ardoise implementation,
  VT100/ANSI emulator, non-blocking Linux PTY, and headless benchmarks
