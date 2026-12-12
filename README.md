# Ardoise

Every terminal session you have, on this computer and on the others, in one window.

![Ardoise](docs/screenshots/main.png)

- **Every computer.** The resizable, collapsible side panel lists this computer and each remote one with its sessions,
  open tab trees, program icons, and a `+` button to open a tab directly. "Add a computer" takes its name and address
  (a Tailscale name, `host:port`, or a forwarded socket); the list is Rex's own, so `rex -S studio` knows it too.
- **Sessions, tabs and panes.** A session holds tabs, each split into panes. Ctrl+K opens the command palette;
  Ctrl+Shift+K switches sessions. Ardoise remembers each pane's text zoom when you reopen the window.
  Ctrl+0 or the title bar zoom pill resets the focused pane's zoom.
- **Shells that stay.** Shells run in Rex. Close the window and open it again: each pane comes back on your last
  focused session with its screen and scroll position intact.
- **What runs is visible.** Tabs and sidebar rows show program brand icons, build progress (OSC 9;4), agent attention
  (OSC 7501), and command failure (OSC 133).
- **Today's terminal protocols.** Kitty keyboard and graphics, OSC 8 hyperlinks and clickable plain-text URLs
  (`Ctrl+Click`), high-contrast inverted selection, remote clipboard, notifications, synchronized output, light and dark
  reports, styled underlines.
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
