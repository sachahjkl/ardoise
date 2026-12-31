# Ardoise

Every terminal session you have, on this computer and on the others, in one window.

![Ardoise](docs/screenshots/main.png)

- **Every computer.** The resizable, collapsible side panel lists this computer and each remote one with its sessions,
  open tab trees, program icons, and a `+` button to open a tab directly. "Add a computer" takes its name and address
  (a Tailscale name, `host:port`, or a forwarded socket); the list is Rex's own, so `rex -S studio` knows it too.
- **Sessions, tabs and panes.** A session holds tabs, each split into panes. Ctrl+K opens the command palette;
  Ctrl+Shift+K switches sessions. Ardoise remembers each pane's text zoom when you reopen the window.
  Ctrl+0 or the title bar zoom pill resets the focused pane's zoom.
- **Separate windows.** Drag a session or tab out of the sidebar, or drag a tab out of the title bar.
  Drag a detached tab by its label back into the title bar to choose its position.
  Drop it in the empty space before the title bar controls to put it last.
  If space is tight, the session picker shows only its icon during the drag.
  If the tab still does not fit, its floating preview stays visible.
  Drop a detached session on its computer to keep its position. Press Escape to cancel a drag.
  Closing the separate window also returns the session or tab to its original position.
- **Shells that stay.** Shells run in Rex. Close the window and open it again: each pane comes back on your last
  focused session with its screen and scroll position intact.
- **What runs is visible.** Tabs and sidebar rows show program brand icons, build progress (OSC 9;4), agent attention
  (OSC 7501), and command failure (OSC 133).
- **Today's terminal protocols.** Kitty keyboard and graphics, OSC 8 hyperlinks and clickable plain-text URLs
  (`Ctrl+Click`), high-contrast inverted selection, remote clipboard, notifications, synchronized output, light and dark
  reports, styled underlines.
- **Instant and smooth.** The window shows its prompt before you can look for it, and a flood of output never freezes
  it (src/md/features/budgets.md).

Ardoise installs itself on Windows and Linux. It supports English and French.

**Mac (Apple Silicon, macOS 13 or later):** Download the DMG and its `.sha256` file from the [latest release](https://github.com/sachahjkl/ardoise/releases/latest).
In Terminal, run `shasum -a 256` followed by the DMG path. Compare the result with the hash in the `.sha256` file.
If the checksum matches, open the DMG and drag Ardoise to Applications.
Use **Settings > Updates** to check for a signed update. Restart Ardoise when the update is ready.
The app has an ad hoc signature. Apple has not notarized it. macOS can block the first launch.
Connect to a running Rex server with `-S` or `REX_SERVER`. This also works on macOS 13 and 14.
Automatic discovery through the official Rex app requires macOS 15 or later.

## Work across terminals

In Classeur, press F4 to open a local shell in the current folder. Press Shift+F4 to use the selected folder.
If Ardoise shows a remote computer, the new tab still opens on this computer.
From a launcher, use `ardoise --working-directory <folder>` to specify a folder even when starting from home.

Select a session by name. Its number counts terminals in this window. Use the arrow to show its tabs.
When the sidebar is hidden, click the session name in the title bar to switch sessions.
Search by computer, session, tab or folder. A tab match reveals the tab even in a closed group.
Hover over a session or focus it to add a terminal or pin the session above the others on its computer.
Drag computers or sessions to reorder them. Right-click a computer to choose its color. The sidebar menu can hide
disconnected computers. Hover over a tab to see its folder and recent output.

Drag a tab to reorder it or drop it on a session on the same computer. To move a pane, hold Alt and drag it
to an edge of another pane. Double-click a divider to give both sides equal space.

| Shortcut | Action |
| --- | --- |
| Ctrl+Alt+Enter | Return to the previous pane, even on another computer. |
| Ctrl+Alt+T | Duplicate the tab layout with new shells in the reported folders. |
| Ctrl+Alt+Shift+T | Undo a recent tab or pane close. Rex keeps it running for about a minute. |
| Ctrl+Alt+Shift+Arrow | Move the nearest divider on that axis. |
| F2 | Rename a focused sidebar item. |
| Ctrl+Shift+J | Jump to the next pane waiting for input. |
| Ctrl+Shift+R | Search output on connected computers. Press Enter to switch to a matching pane. |
| Ctrl+Shift+U | Show up to 26 targets. Press a letter to copy, Shift+letter to open, or Escape to cancel. |

Open **To review** from the sidebar menu to see task states and elapsed times. If a hidden command takes at
least ten seconds, click its completion notification to return to the pane.

In the command palette, **Command history** searches the last 128 commands reported by the shell in this pane.
Select one to copy it. **Copy last command** copies the latest command directly. Both use OSC 133 shell integration.

Ctrl+click a local path such as `src/main.fm:142:8` to open it in VS Code. Relative paths need a folder reported
by the shell. Remote paths can be copied. When you scroll up, the bottom button counts incoming lines.
If the shell lacks bracketed paste, Ardoise previews text with line breaks before sending it.

## Build

```sh
git clone --recurse-submodules https://github.com/sachahjkl/ardoise
cd ardoise
nix develop        # Linux: the pinned Formula compiler, prebuilt native libraries, the hooks
./build.sh         # Windows: build.bat
```

[docs/development.md](docs/development.md) says the rest. MIT licence; libghostty-vt is MIT.
