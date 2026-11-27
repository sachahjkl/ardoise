# The server's protocol (shellserver)

One protocol between a server and every client: the window, the command line, the far end of an SSH link, and Tower
once it moves to it. Frames on a byte stream: a length (u32, little endian, the kind's byte included), a kind, a
payload.

| Kind | Payload | Way |
|---|---|---|
| Hello | JSON: protocol, program, version, libghostty-vt's commit, the client's name | both, first |
| Request | JSON: id, method, params | to the server |
| Reply | JSON: id, result or error | to the client |
| Event | JSON: event (sessions, bell, notify, clipboard, exit), its data | to the client |
| Output | pane u32, offset u64, bytes | to the client |
| Input | pane u32, bytes | to the server |
| Snapshot | pane u32, offset u64, cols u16, rows u16, native u8, data | to the client |
| Size | pane u32, cols u16, rows u16, cell_w u16, cell_h u16 | both |

## Decisions

- **JSON for what controls, binary for what flows.** The control plane is the API the command line and scripts call
  (`api list`, `api describe`, `api call`): readable, self-described, small. A pane's bytes go in binary frames, with no
  encoding and no copy beyond the queue: the flood's path is the PTY, the parse, one frame, the socket.
- **The window keeps its own terminal per pane.** It receives a snapshot of the reference terminal, then the PTY's bytes
  with their offset, and feeds its copy. It renders and encodes keys locally: an echo costs one round trip over a local
  socket, never a render on the server. A reconnection asks from its offset: the server's ring (1 MiB per pane) sends the
  bytes missed, else a snapshot.
- **A slow client never slows a pane.** Each client has a queue; the pane's reader only appends to it. Past 16 MiB, the
  pane's output is dropped for that client and a snapshot is owed: the writer sends it once the queue has drained to
  half. A window over a slow SSH link shows the screen as it is now, not a minute of backlog.
- **What is typed bypasses the output.** Input frames are written to the PTY by the client's reader at once; Ctrl+C under
  a flood reaches the program before the next block is read.
- **A pane's size is its smallest client's.** Every attached client votes with its grid (pane.attach, Size frames); the
  pane takes the minimum, and a Size frame in the stream's order tells each client, so that what follows is drawn at
  the size it was written for. A client that leaves gives its vote back.
- **One answerer.** Only the server's reference terminal answers the program (device attributes, reports, colour
  queries): a pane with no window attached still answers, and two windows never answer twice. The window's theme is
  given to the server (theme.set) so that the answers match what the person sees.
- **Snapshots need the same libghostty-vt.** Its snapshot format has no stability promise. The hello carries the commit;
  a client of another one gets the screen as VT text (the formatter's VT output) instead.
- **Groups.** A session may carry a group, the program whose session it is (Tower's: "tower"). `session.list` filters
  by group and folder; the window shows every group's sessions ([../infrastructure/tower.md](../infrastructure/tower.md)).
- **Security.** Local only: a Unix socket in a 0700 folder with the peer's uid checked, or a named pipe whose descriptor
  grants the owner alone and refuses remote clients. Another machine is reached through SSH: `ssh host ardoise server
  --stdio` bridges to that machine's own server (`ssh_connect`, shared by the window and Tower), and the identity is the
  SSH login. No TCP, no password of the product.

## Refused

- **HTTP and WebSocket (Rex's transport).** A second stack for a local socket, and an attack surface for nothing: SSH
  already authenticates the distant case. Tower's link to a remote opencode server, if it wants this server there, goes
  through the same SSH bridge or a WebSocket adapter of its own around a Link.
- **Rendering on the server** (sending cells): every key's echo would wait for the server's render, and two windows of
  different fonts would fight over one grid.
- **The last active client's size** (tmux's latest): the owner chose the smallest, so that no client ever sees a pane cut.
