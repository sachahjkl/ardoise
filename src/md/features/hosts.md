# Hosts

Ardoise is the control tower of the person's terminal sessions: the ones on this computer and the ones on every other
computer that runs a Rex server. One window shows every host, its state and its sessions, and opens any session as a
local one.

## Decisions

- **Rex owns the list of hosts.** The local server keeps it (`hosts.list`, `hosts.put`, `hosts.remove`, the event
  `hosts_changed`), and every device and the `rex` command line read the same list from the person's home. Ardoise keeps
  no list of its own: adding a computer in Ardoise adds it for `rex -S studio` too, and the reverse.
- **One connection per host.** Each host has its own `Conn`: its threads, its model, its panes, its reconnection. The
  local server's connection is the first and reads the list. A host's connection starts when the list names it and
  stops when the list drops it. Nothing in one host's connection waits for another's.
- **The window shows one session; `app.conn` is its host's connection.** Tabs, panes, keys and actions work on that
  connection, unchanged. Opening a session of another host only changes which connection is shown.
- **Endpoints are tried in the list's order** until one answers; the next try starts again at the first. The forms are
  those of `rex -S`:
  - `unix:///path` or a path: a Unix socket (the local end of an `ssh -L` forward). Ardoise's own WebSocket framing.
  - `host:port`: `ws://` over TCP.
  - a name with no port, such as `studio.tail1234.ts.net`: `wss://` on 443, the server's Tailscale HTTPS.
  - a `ws://`, `wss://`, `http://` or `https://` URL, as given.
  The network forms go through gt:http's WebSocket (libcurl, WinHTTP): TCP, TLS and a proxy are the system's.
- **A host that is this computer is not shown twice.** A host whose `host_id` is the local server's is the local host.
- **The sidebar is the tower.** Each host is a row with its state (connecting, ready, lost, refused) and its sessions
  under it; a session row opens it. A host's menu makes a new session there or removes the host. "Add a computer" asks
  a label and its endpoints and calls `hosts.put`.

## State machines

- A host's connection: connecting (each endpoint in turn) → ready → lost (tries again after 50 ms, doubling to 3 s,
  from the first endpoint) → ready. Refused (403, or no API revision in common) says the server's reason and tries
  again at the slow pace.
- The list: absent until the local connection is ready → the result of `hosts.list` → replaced at each
  `hosts_changed` whose hash differs.

## Refused

- **An SSH bridge started by Ardoise** (`ssh host ardoise server --stdio`, the old `sessions.hosts` setting): Rex has
  its own listeners and identities (Tailscale, TCP), and an `ssh -L` forward already gives a `unix://` endpoint with no
  code here.
- **A list of Ardoise's own**: two lists diverge, and the person would add each computer twice.
- **One window per host**: a tower sees every host at once.

## Subtleties

- A remote session's panes stream over its host's connection: the data tickets are that server's, and a ticket works
  only on a connection of the same user.
- Over plain TCP, the server admits only what its access rules allow (`--allow-anonymous`, Tailscale identities): a 403
  is the server's word, shown as is.
