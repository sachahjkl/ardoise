# Roadmap

## Now

- **The first version.** A terminal whose shells live in a server: sessions, tabs and panes, the window closed and
  opened again with every pane where it was, another computer joined over SSH, Ctrl+K to switch sessions, the command
  line and its JSON API (src/md/README.md).

## Next

- **Read-only sharing.** A session shown to another person, who watches without typing.
- **A service at login.** The server started with the session (a systemd user unit, a Windows task), so that the first
  window finds it running.

## Later

- **Scripting.** A small language of the suite (psychoscript) for keys, actions and small dialogs, on the same API the
  command line uses.
- **Text sizing (OSC 66).** Larger and smaller text in a cell, once libghostty-vt renders it.

## Maybe

- **macOS.** The platform code is behind one interface (the PTY, the server's socket, the window's events): a macOS
  backend plugs in when the toolkit has one.
