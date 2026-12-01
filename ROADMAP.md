# Roadmap

## Now

## Next

- **rex open.** A link or a file that `rex open` sends from any terminal opens on this computer, `$BROWSER` sign-in
  flows included: Ardoise answers Rex's `client_perform_requested` and `client_call_requested`.
- **Calls that survive a lost connection.** A new session, tab or split asked while a host's connection drops is sent
  again with Rex's `idempotency_key`, and is never made twice.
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
