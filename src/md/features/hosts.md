# Hosts

Ardoise is the control tower of the person's terminal sessions: the ones on this computer and the ones on every other
computer that runs a Rex server. One window shows every host, its state and its sessions, and opens any session as a
local one.

## Decisions

- **A folder from the desktop belongs to this computer.** Send the absolute path with the launch token.
  Wait for the local model before creating the tab. A first launch with a folder creates the first shell
  there instead of starting an extra shell at home. In-window commands still target the displayed host.
  Show the window before using the launch token. Wayland restores a minimized surface through activation.
  Keep the token until the requested block owns the keyboard and its screen has loaded. Activating on receipt
  can send the first characters to the old shell, even on another computer. Never replay keys across shells.
  The pane marks the request ready during the build. Only the main host's after-frame hook can
  raise the window. Wayland dispatch uses foreign callbacks that Formula rejects during a build.
  Bind the create call to the control that supplied the displayed local model on macOS.
  If that control is lost, finish the request without sending or retrying it on a replacement.

- **Rex owns the shared list of hosts, with a local fallback.** When a writable local Rex server is connected, "Add a
  computer" stores the host via `hosts.put` so every device and the `rex` command line see the same list. When no local
  Rex server runs (for example on Windows) or the local server refuses `hosts.put` (a read-only system server), Ardoise
  stores the computer in its own `hosts.json` beside `prefs` and connects immediately. The sidebar merges both lists
  without duplicating labels.
  On macOS, the dialog can hide its fields while the worker still writes the file.
  Wait for the save reply to close the dialog before testing a reload in a second window.
- **One connection per host.** Each host has its own `Conn`: its threads, its model, its panes, its reconnection. The
  local server's connection is the first and reads the list. A host's connection starts when the list names it and
  stops when the list drops it. Nothing in one host's connection waits for another's.
- **The window shows one session; `app.conn` is its host's connection.** Tabs, panes, keys and actions work on that
  connection, unchanged. Opening a session of another host only changes which connection is shown. When the local
  server is absent and no session is open, the window shows a clear empty state with a direct "Add a computer" action,
  or the connection status and error of the selected remote computer; when a remote computer connects while the local
  server is offline, it is shown automatically.
- **Endpoints are tried in the list's order** until one answers; the next try starts again at the first. The forms are
  those of `rex -S`:
  - `unix:///path` or a path: a Unix socket (the local end of an `ssh -L` forward). Ardoise's own WebSocket framing.
    In the macOS host dialog, a local socket address takes the rest of the field as literal path bytes.
    Put any preceding network or SSH endpoints before it. This keeps spaces and percent signs unambiguous.
  - `ssh://[user@]host[/remote/socket]`: connects over SSH to the remote Rex Unix socket (defaulting to
    `/run/rex/server.sock`). Two transports are selectable globally via `ssh.transport` and overridable per host in the
    "Add a computer" dialog and host context menu (`Default`, `Built-in`, `System`, persisted in `hosts.json`):
    - **Built-in (`internal`, default)**: Ardoise's in-process pure-Formula SSHv2 client (`std:net/ssh`). One
      reference-counted `Ssh_Session` (single TCP connection) multiplexes the control WebSocket and every pane's data
      stream directly over `direct-streamlocal@openssh.com` channels — zero `ssh` subprocesses, zero local Unix sockets,
      and zero ephemeral loopback ports, on both Linux and Windows.
    - **System (`system`)**: spawns the system `ssh -N -T -L <local>:<remote> -- <dest>` command (local Unix socket on
      Linux, ephemeral `127.0.0.1:<port>` loopback port on Windows), owned by the control connection so every pane's
      data stream reuses the same tunnel.
  - `host:port`: `ws://` over TCP, dialed directly with OS hostname resolution (`getaddrinfo` on Linux, `GetAddrInfoW`
    on Windows, IPv4 and IPv6) and Ardoise's WebSocket framing.
  - a name with no port, such as `workhorse` or `studio.tail1234.ts.net`: tries `wss://` on 443 first (for servers
    exposed over Tailscale HTTPS), then falls back to `ssh://<name>` on both Linux and Windows so adding a host by its
    plain name works even when its Rex server listens only on `/run/rex/server.sock`.
  - a `ws://`, `wss://`, `http://` or `https://` URL, as given.
- **A host that is this computer is not shown twice.** A host whose `host_id` is the local server's is the local host.
- **The sidebar is the tower.** Each host is a row with its state (connecting, ready, lost, refused) and its sessions
  under it; a session row opens it. Clicking an unreachable host selects it so the main pane shows its error details. A
  host's menu makes a new session there or removes the host. "Add a computer" opens a two-field dialog: a required Host
  field (hostname or IP, optional `:port`) and an optional Name field (defaults to the host when blank), with inline
  validation errors.

## State machines

- A host's connection: connecting (each endpoint in turn) → ready → lost (tries again after 50 ms, doubling to 3 s,
  from the first endpoint) → ready. Refused (403, or no API revision in common) says the server's reason and tries
  again at the slow pace.
- The list: absent until the local connection is ready → the result of `hosts.list` → replaced at each
  `hosts_changed` whose hash differs.

## Refused

- **A custom server-side stdio bridge** (`ssh host ardoise server --stdio`, the old `sessions.hosts` setting): Rex
  already listens on `/run/rex/server.sock`, so plain `ssh -L` socket forwarding reaches it directly without starting a
  second server.
- **A list of Ardoise's own**: two lists diverge, and the person would add each computer twice.
- **One window per host**: a tower sees every host at once.

## Subtleties

- A remote session's panes stream over its host's connection: the data tickets are that server's, and a ticket works
  only on a connection of the same user.
- Over plain TCP, the server admits only what its access rules allow (`--allow-anonymous`, Tailscale identities): a 403
  is the server's word, shown as is.
