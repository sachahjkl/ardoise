# Programs that come back (OSC 7577)

The Program Resume Protocol (superlogical.com/rex/docs/build/program-resume, revision 0.5): a program tells its
terminal the command that brings it back, and the terminal may run it after a restart.

## Decisions

- **Every pane gets its own token** (OSC7577_TOKEN, 192 random bits, base64url), new at each start, never inherited
  from the server's own environment.
- **Checked as the specification asks**: the mac (SHA-256 of the body, a colon, the token) before anything else; the
  time within a minute of the server's clock; a report older than the last accepted one for its pid ignored; every key
  strict (base64 with correct padding, UTF-8 without control characters, a first argument that is a bare name or an
  absolute path and does not start with a dash, unknown keys ignored unless `need` names them). A report that fails the
  mac or the time is ignored; a malformed one is rejected and clears the pane's record.
- **Trust rules, none by default.** A record runs only if a rule names its program (the file's name or its whole path):
  the settings' list, given to the server (resume.rules) and kept in its state file.
- **How it runs**: after a restart, the pane is the person's shell in its folder, and the command is typed into it,
  each argument quoted, after a `cd` to its cwd: it runs in the shell's environment, as the specification asks.
- **The window shows the command escaped** (it may hold misleading characters).
