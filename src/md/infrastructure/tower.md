# Tower on the shared server

Tower's terminal panel and ardoise use one server of shells per account and machine (`trame:shells` once it moves, today
`src/shellserver`). A shell Tower opens is a pane ardoise can attach to, and the reverse. This file says what Tower
changes; nothing in it is built in Tower by this work.

## Decisions

- **A group per program.** Tower's sessions carry `group = "tower"`, one session per project folder (`dir`). Tower asks
  `session.list {group:"tower", dir}` and shows only its own; ardoise lists every session, Tower's with "tower" in their
  detail. A group is a label, not a wall: the person may attach to any pane from either program.
- **A terminal of Tower is a tab.** Tower's list of terminals for a folder is the tabs of that folder's session; a
  terminal's title is the tab's (`tab.rename`). Tower has no splits: each tab holds one pane.
- **No WebSocket in the server.** A remote opencode server's shells are that machine's server, reached by SSH
  (`ssh_connect`, the same as `ardoise attach`). If Tower must reach shells through opencode's HTTP origin instead, the
  adapter is Tower's: a WebSocket whose messages are the protocol's frames, around a `Link` (protocol.md, "Refused").
- **One answerer.** Tower's terminals stop answering the programs' queries (the server's reference terminal answers);
  Tower gives its theme to the server (`theme.set`) so that colour queries get its colours.

## What Tower changes

| Tower today (opencode `/api/pty`, `src/terminal.odin`) | On the server |
|---|---|
| `GET /api/pty?directory=`: the terminals of a folder | `session.list {group:"tower", dir}`, its session's tabs |
| `POST /api/pty` (title, folder) | the folder's first: `session.new {group:"tower", dir, name}`; then `tab.new {session, dir}` |
| `DELETE /api/pty/<id>` | `tab.close {tab}` |
| restart a terminal | `tab.close`, then `tab.new` in the same folder (a new pane id) |
| rename | `tab.rename {tab, title}` |
| the WebSocket stream, its retry and backoff | `pane.attach {pane, cols, rows, from}`: a snapshot, then Output frames with their offset; a reconnection asks from its offset |
| keys sent as text over the socket | Input frames (`client_input`) |
| its size | Size frames (`client_size`); the pane takes the smallest client's, the Size frame back says which |
| `Term_Conn`, `term_thread`, `term_news` | `ss.client_connect` (local, starts the server when none runs) or `ss.ssh_connect` (remote), with `Client_Hooks` on the client's reader |
| `src/vt.odin`, `src/vt_gen.odin` (its own binding) | `trame:vt` |
| its terminal widget's source over libghostty | termview's `vt_screen.odin`: `screen_feed`, `screen_load` (a snapshot), `screen_resize` |
| `build_vt` and `vtgen` in its tool | `tk build_vt` and `tk vt` |

- **The program a terminal runs.** opencode started the shell with the project's environment; the server starts the
  account's shell in `dir`. If Tower needs opencode's variables in it, `session.new` and `tab.new` take a `command`; an
  `env` parameter is the next addition if a list of variables is needed.
- **Events.** `events.subscribe` gives Tower the model on each change (titles, exits, OSC 7501 statuses), the bell, the
  notifications and the clipboard: the panel's dot and its notifications come from them.
