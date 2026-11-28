# Ardoise

Terminal client for Rex.

- **Sessions, tabs and panes.** A session holds tabs (Rex windows), each split into panes (Rex terminal blocks). Ctrl+K opens the command palette (commands, sessions, and settings); `@` or clicking the session button switches sessions directly.
- **Powered by Rex.** Shells run in your Rex server (`/run/user/<uid>/rex/server.sock` or `/run/rex/server.sock`). Close the window and open it again: each pane restores from Rex's Ghostty snapshot stream.
- **Another computer, over SSH.** `ssh://you@host` lists that computer's sessions beside yours.
- **What runs is visible.** A tab shows that a build runs (OSC 9;4), that an agent waits for an answer (OSC 7501), that
  a command failed (OSC 133); the taskbar's button shows the progress and asks for your attention.
- **Today's terminal protocols.** The kitty keyboard and graphics, hyperlinks, the remote clipboard, notifications,
  synchronized output, light and dark reports, styled underlines.
- **Instant and smooth.** The window shows its prompt before you can look for it, and a flood of output never freezes
  it (src/md/features/budgets.md).
- **A command line and a JSON API.** `ardoise ls`, `ardoise run --wait`, `ardoise capture`, `ardoise api`.

One file for Windows and Linux, in English and in French. It installs itself and updates itself.

## Build

```sh
git clone --recurse-submodules https://github.com/sachahjkl/ardoise
cd ardoise
nix develop        # Linux: the pinned Odin and Zig, Rust, the hooks
./build.sh         # Windows: build.bat
```

[docs/development.md](docs/development.md) says the rest. MIT licence; libghostty-vt is MIT.
