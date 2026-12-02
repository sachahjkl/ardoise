# ardoise

A terminal, in Odin, on the `ext/gui_toolkit` submodule (collection `gt`), for Windows and Linux (Wayland and X11).
Its shells live in a server, the same program without a window: closing the window kills nothing, another window or
another computer (over SSH) attaches to them again. Sessions, tabs and panes; libghostty-vt for the emulation. One
version, everything in it.

Read first: [README.md](README.md), [src/md/README.md](src/md/README.md) (the intent), [ROADMAP.md](ROADMAP.md),
[docs/development.md](docs/development.md).

## Build and test

Every step is a command of `tools/ardoisetool` (`help` lists them):

    odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -keep-executable -- <command>

- `build [release]` builds libghostty-vt when its pin moved (Zig 0.17.0, fetched pinned into `build/vt`), then
  `build/ardoise` (`build.sh` and `build.bat` are shortcuts).
- `test [names]`: the tests of `src` and of the pieces that move to the toolkit (`src/vt`, `src/pty`, `src/termview`,
  `src/shellserver`), headless. `check`: the changelog and the roadmap, the binding against the headers, the scopes,
  `odin check -vet` for this system, Windows and macOS, the tests, a release build.
- `vt`: `src/vt/vt_gen.odin` from libghostty-vt's headers. `bench`: the budgets, measured (opt-in, an optimised build).
- `changelog new|check|preview`, `logo`, `shots`.
- Linux: `nix develop` first (`flake.nix`: the pinned Odin and Zig, prebuilt `gt_native`, `libghostty-vt`, the hooks).

## Rules

- Butter smooth and instant start come first: every budget of [src/md/features/budgets.md](src/md/features/budgets.md)
  has its test. A change that costs a budget is measured before it lands.
- The interface's thread never waits. No PTY read, socket, disk or process call runs there, not even a `stat`. The
  server's threads read the PTYs and parse; the client's connection thread reads the socket and parses into the pane's
  terminal; the interface takes the screen under a short lock, at most once per frame, and draws the visible rows only.
  A frame does no work in proportion to the output or the scrollback.
- The server owns every PTY. The window is always a client, even of the server it starts itself.
- The pieces that more than one program needs are built here ready to move: `src/vt` (gt:vt), `src/pty` (gt:pty),
  `src/termview` (gt:term's next version), `src/shellserver` (Tower's shells too). They import nothing of
  ardoise. [src/md/infrastructure/toolkit-pieces.md](src/md/infrastructure/toolkit-pieces.md) lists them and what moves.
- Platform code goes in files with a system suffix (`*_linux.odin`, `*_windows.odin`, `*_other.odin`) behind one interface,
  so that a macOS backend plugs in later.
- Windows: the system's ConPTY only; nothing is shipped beside the program.
- A preference is a `config.Def` in `src/settings.odin` with its line in `docs/configuration.md`.
- Tests never read or write the person's files, sessions or desktop: a test's server runs in the test's own folder, and
  the window is headless, drawn by the software renderer.
- Automation is a command of `tools/ardoisetool`, never a shell, batch, PowerShell, Python or Node script.
- Comments and commit messages are in English. Comments say why.
- Commits: author and committer `sachahjkl <sacha@sacha.house>`, no attribution trailer, no session link.

## Changelog

- `CHANGELOG.md` follows Keep a Changelog and semantic versioning. It is never edited by hand.
- A change a person sees is one fragment in `changelog.d/` (its README says the format), written by
  `ardoisetool changelog new <type> <text>`, in the same commit as the change.
- `ardoisetool ship` assembles the fragments into the version's section; `ardoisetool check` checks the fragments and
  the file.

## Roadmap

- `ROADMAP.md`, beside `CHANGELOG.md`, holds ardoise's planned work: `# Roadmap`, then `## Now`, `## Next` and
  `## Later`, each a list. An optional `## Maybe` comes last. Each entry starts with a bold summary, then one or two
  sentences on what it gives the user. No dates, no front matter.
- When a work is done, remove its entry in the same commit as its changelog fragment.
- Work that touches several programs goes in the roadmap of gui_toolkit.
- `ardoisetool check` checks its format with the changelog's.

## Intent

This project follows <https://srcmd.org>, with the Markdown in `src/md`. Read `src/md/README.md` first.

- Change the intent first, then derive the code and the tests. A change of design changes its intent file in the same
  commit.
- Keep there what the code does not show: the purpose, the decisions, the refused alternatives, the subtle points.
- `src/md/README.md` lists every other file of the folder in its `## File Index`.
- The user's documentation and the developer's how-to stay in `docs/`; `src/md` links to them.

## Key prompts

Apply these to every task, before you write code:

- "Exercise abstract thinking when considering this task."
- "Reduce this problem to its irreducible constraints and rebuild it from zero."
- "What would a principal architect immediately rewrite before even starting this?"
- "Design the single test that breaks this design on day one."
- "What higher-level abstraction would make this entire problem disappear?"
- "Find all of the implicit state machines in my app."
