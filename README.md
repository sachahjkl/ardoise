# Ardoise

A terminal that keeps your shells alive: close the window, open it again here or from another computer, and every pane
is where you left it.

- **Sessions, tabs and panes.** A session is a project: its tabs, each split into panes. Ctrl+K switches between them,
  and makes a new one from the same field.
- **Nothing dies with the window.** The shells run in ardoise's server. Open the window again: each pane comes back with
  its screen and all its history.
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
