# Ardoise and Rex

Ardoise is a client of Rex (`rex.control.v1`, API revision 24, and `rex.data.terminal.v1`). Rex owns the sessions, the
windows (Ardoise's tabs), the layouts and the blocks (its panes), runs their programs, keeps them across restarts and
answers the programs. Ardoise draws, takes the keyboard and the pointer, and calls Rex. Rex's own reference is its
`/llms.txt`.

## Connections

- **Control**: one WebSocket per host at `/api/control`. Requests carry a string id; replies come in any order, events
  come between them. `session.bootstrap` gives the session list, the selected session's view and the data tickets of
  its terminals in one round trip.
- **Data**: one WebSocket per pane shown, at `/api/data`, opened with a ticket of `data.connect` (or of the bootstrap).
  It starts with a Ghostty snapshot (`GHOSTSNP`), then carries the terminal's bytes with Rex's own messages (resize,
  theme, child_exited) as APC sequences signed with the stream's nonce. The window parses them into its own terminal.
- **Transport**: a Unix socket or a named pipe for the local server, with Ardoise's own WebSocket framing; `ws://` or
  `wss://` for a host on the network, through trame:http ([../features/hosts.md](../features/hosts.md)).
  macOS uses the same framing on Unix sockets, plain TCP and explicit SSH forwards.
  Secure WebSockets use Trame with Network.framework. See [Rex transports](../features/mac-transports.md).
  An explicit server takes precedence over `REX_SERVER`. If neither is set on macOS, the worker
  [asks Rex for its personal socket](../features/mac-discovery.md). An absent server leaves the host list available.
  A forwarded launch never opens a second connection during startup.
  Darwin uses Formula's system bindings for Unix addresses and TCP name resolution. Reject embedded NUL bytes
  before a path or host reaches the system so its C representation cannot select a different endpoint.
  The system resolver runs on the connection worker. Its result list stays live through the last connect attempt.
  After resolution, all TCP candidates share one connect deadline. The HTTP upgrade and Rex welcome share a
  separate deadline, even when the peer sends partial frames. After welcome, an idle reader waits for either peer
  traffic or local shutdown.
  Darwin teardown shuts down both directions before joining the reader. It does not take the frame write lock
  to send a close frame to a stalled peer. The interface queues requests while the window is active.
  The Darwin tests use a private Unix listener and ephemeral IPv4 and IPv6 loopback ports.
  A bound TCP socket that does not listen tests connection refusal without a race for a free port.
  A minimal Rex peer withholds startup replies or leaves a frame incomplete to exercise the deadline and shutdown.

## Decisions

- **The model is Rex's views, parsed whole.** A `session_view_changed` with a higher revision asks `session.view`;
  the window's model is rebuilt from the views on the connection's thread and swapped (connection.odin). Nothing is
  patched in place.
- **What a program says is a block event.** The title, the folder, the program in the foreground, the OSC 7501 status,
  the OSC 9;4 progress, the bell, notifications, copies and exits come as `block_event`s of
  `com.superlogical.terminal` on the connection attached to the session. They only tell changes: a pane shown for the
  first time is asked once for its title, its processes, its status and its folder (pane_live.odin).
- **One write in flight per pane.** Rex runs `terminal.write` calls at the same time, so two in flight can swap their
  text. What is typed while a write waits for its reply goes as one write after it.
  A tab transfer changes the block's session without changing its ID. A reply still belongs to the route that sent
  the write. A failure from the former route must not discard unsent bytes for the new route. Never resend bytes
  from the failed write itself. When the control connection changes, discard bytes queued for the former control.
- **Errors are said.** A call the person asked for and the server refused puts the server's message in the status bar.
- **A call that makes something is never lost and never made twice.** `session.create`, `session.new_window` and
  `session.new_split` carry an `idempotency_key`. If the connection is away or drops before the reply, the call waits
  and goes again, with the same key, once the host is back (at most 5 times); Rex returns the first answer.
- **The window performs `client.url.open`.** It declares the action with `client.keymap`, and `rex open` asks it with
  `client.perform`. A web page opens at once; any other link asks the person first, since any client of the server
  may ask.

## Refused

- **Ardoise's own server of shells** (the shellserver of 0.2): Rex already owns sessions, persistence, remote access and
  identities, and Tower and the `rex` command line share them.
- **`client.key` for typing**: it runs Rex's key bindings; Ardoise encodes keys itself (the kitty protocol included) and
  writes bytes.
