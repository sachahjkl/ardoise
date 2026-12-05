# Ardoise

Every terminal session you have, on this computer and on the others, in one window.

- **Every computer.** The side panel lists this computer and each other one with its sessions; a click opens a
  session, wherever it runs. "Add a computer" takes its name and its address (a Tailscale name, `host:port`, or a
  forwarded socket); the list is Rex's own, so `rex -S studio` knows it too.
- **Sessions, tabs and panes.** A session holds tabs, each split into panes. Ctrl+K opens the command palette;
  Ctrl+Shift+K switches sessions.
- **Shells that stay.** Shells run in Rex. Close the window and open it again: each pane comes back with its screen.
- **What runs is visible.** A tab shows that a build runs (OSC 9;4), that an agent waits for an answer (OSC 7501), that
  a command failed (OSC 133); the taskbar's button shows the progress and asks for your attention.
- **Today's terminal protocols.** The kitty keyboard and graphics, hyperlinks, the remote clipboard, notifications,
  synchronized output, light and dark reports, styled underlines.
- **Instant and smooth.** The window shows its prompt before you can look for it, and a flood of output never freezes
  it (src/md/features/budgets.md).

One file for Windows and Linux, in English and in French. It installs itself and updates itself.

## Build

```sh
git clone --recurse-submodules https://github.com/sachahjkl/ardoise
cd ardoise
nix develop        # Linux: the pinned Formula compiler, prebuilt native libraries, the hooks
./build.sh         # Windows: build.bat
```

[docs/development.md](docs/development.md) says the rest. MIT licence; libghostty-vt is MIT.
