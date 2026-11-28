# ardoise: intent

ardoise is a terminal whose shells outlive its window. A server, the same program without a window, owns every
pseudo-terminal; a window is a client of it, and so is a window on another computer over SSH, and so is the command
line. This folder follows <https://srcmd.org>: it records why the code has its shape. The plan is
[ROADMAP.md](../../ROADMAP.md); the developer's how-to is [docs/development.md](../../docs/development.md).

## Overview

- Odin on gui_toolkit (collection `gt`), for Windows and Linux. Emulation: libghostty-vt 1.0 (MIT), linked
  statically, built from its tag with Zig 0.17.0 pinned (`src/vt`).
- Three roles, one binary: `ardoise` (a window), `ardoise server` (no window: the sessions), `ardoise <verb>`
  (the command line: `ls`, `new`, `attach`, `run`, `capture`, `send`, `kill`, `api`, `events`). Each client speaks one
  protocol to the server ([api/protocol.md](api/protocol.md)): JSON for what controls, binary frames for the bytes of a
  pane.
- The server owns the model: sessions hold tabs, tabs hold a tree of panes, a pane is a PTY and a reference terminal.
  It keeps the layout, the folders and the programs' resume commands on disk, and gives them back after a restart
  ([data/sessions.md](data/sessions.md)).
- A window attaches to the panes it shows: it receives a snapshot of the pane's terminal, then the PTY's bytes with
  their offset, and feeds its own copy of the terminal. Rendering and the encoding of keys stay in the window: a key's
  echo costs one round trip over a local socket, nothing more ([features/attach.md](features/attach.md)).
- The pieces that more than one program needs are packages that import nothing of ardoise, ready to move to the
  toolkit: `src/vt`, `src/pty`, `src/termview`, `src/shellserver` ([infrastructure/toolkit-pieces.md](infrastructure/toolkit-pieces.md)).
- Butter smooth and instant start are the first requirements. Each budget has a test
  ([features/budgets.md](features/budgets.md)).

## Threads

- **Server**: one reader thread per pane drains its PTY in blocks of 64 KiB, forwards them to the attached clients'
  queues, and parses them into the pane's reference terminal under the pane's lock. One thread per client connection
  writes its queue to the socket; another reads its frames. Nothing waits on a slow client: past a bound, its backlog is
  dropped and it gets a snapshot.
- **Window**: one connection thread reads the server's frames and parses each pane's bytes into the window's copy of the
  terminal, under the pane's lock, in slices of bounded time. It marks the pane changed and wakes the interface once.
  The interface thread takes the screen (`render_state_begin_update` under the lock, `end_update` after it), reads only the
  rows that changed, and draws the visible rows. Keys are encoded on the interface thread into an outbox; the
  connection thread sends them.

## State machines

- The connection to the server: absent → starting the server → connecting → greeting (versions compared) → ready →
  lost (tries again, from each pane's offset) → refused (another version: "update the server" or "update ardoise").
- A pane on the server: starting (its shell spawned) → running → exited (its code kept, its screen kept until the pane
  closes). A spare shell per session is a pane with no tab, started ahead, taken by the next new pane in its folder.
- A pane in the window: detached → attaching (snapshot asked) → attached (streaming) → resyncing (a snapshot replaces a
  backlog that was dropped) → detached.
- A client's size on a pane: the pane's size is the smallest of the sizes its clients give; a client gone gives its
  vote back.
- The program's status in a pane (OSC 7501 and 9;4): none → working (progress) → done / blocked / error → none; a
  blocked pane asks for the person's attention until it is shown.
- A synchronized update (mode 2026): the window holds the last picture until the program releases it, or a bound passes.

## Subtleties

- The window and the server must run the same libghostty-vt: its snapshot format has no stability promise. The greeting
  compares the pinned commit; a server of another one replays the pane as VT text instead ([api/protocol.md](api/protocol.md)).
- The window never parses on its interface thread, and never holds the pane's lock while it draws.
- Tests run a server in their own folder (`ARDOISE_RUNTIME_DIR`), never the person's.

## File Index

- [api/protocol.md](api/protocol.md): the frames between a server and its clients, why JSON and binary, the queues, the
  size, the snapshots, security
- [infrastructure/tower.md](infrastructure/tower.md): Tower's terminals on the shared server, call by call
- [features/attach.md](features/attach.md): the window as a client: its threads, the wake, the early attach, the size
- [data/sessions.md](data/sessions.md): sessions, tabs and panes, the spare shell, the state file
- [features/resume.md](features/resume.md): OSC 7577, the tokens, the checks, the trust rules

- [features/budgets.md](features/budgets.md): the budgets of start, latency, smoothness, throughput and resize, their tests
  and their measures
- [features/termview.md](features/termview.md): the terminal view, what it adds to gt:term, its source over gt:vt and its threads
- [features/themes.md](features/themes.md): the default Terminal theme, the Ardoise slate theme, and the calibrated ANSI 16 palette
- [infrastructure/pty.md](infrastructure/pty.md): the pseudo-terminal, Linux without a fork, Windows' ConPTY, the raw drain
- [infrastructure/toolkit-pieces.md](infrastructure/toolkit-pieces.md): the packages built here for the toolkit, their APIs,
  what moves, what Tower changes
