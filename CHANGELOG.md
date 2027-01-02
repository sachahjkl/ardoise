# Changelog

All notable changes to ardoise are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and the versions follow [semantic versioning](https://semver.org/).

## [0.18.4] - 2027-01-02 12:47

### Changed
- **Manage your licence in Settings.** Select the trial status to open Licence. You can replace your licence or confirm its removal. If verification fails, your current licence stays active.

## [0.18.3] - 2027-01-01 14:49

### Fixed
- **Terminal selection**: The highlight appears, follows the pointer, and clears without a window resize.

## [0.18.2] - 2027-01-01 12:38

### Added
- **Seven-day trial.** The Licence page shows the trial status. All features remain available after the trial ends.

### Changed
- **Mac installation.** Finder shows Ardoise beside the Applications folder. The background shows where to drag the app.

### Fixed
- **Single-line fields.** Text stays visible as you type. On Windows, the caret and selection stay aligned with the text while fonts load.
- **Keep focus after reattaching a session**: The main window keeps the selected detached tab. Late split and reopen replies respect newer choices.
- **Keep each window’s terminal selection**: A detached tab no longer changes the main window’s active tab. When shells open close together, the last request keeps the keyboard.
- **Keep the selected terminal**: A delayed tab confirmation no longer takes the keyboard from a later selection.
- **Return to the previous pane**: Opening a new tab no longer reverses the pane history while Rex confirms selection.
- **Keep the last edit when leaving Settings.** The current edit is validated before Settings closes.
An import stops at the last applied row.
- **Keep the selected terminal and its input.** A delayed folder launch respects later selections, including in detached windows. After a tab transfer, a refused write to the old session no longer drops new input.
- **New sessions open their shells.** The terminal attaches when Rex sends the session view before the creation reply. A later selection keeps its focus. A refused folder request leaves the current session open.
- **Keep closing responsive.** The main window and detached windows leave the screen before Ardoise waits for
disconnect and saves the selected session. Ardoise processes native completions while it waits.
One 30-second limit also covers native window destruction. If Ardoise cannot save the session or
preferences, it reports the failure and cancels the restart, including a launch of the installed copy. A failed
session save leaves the previous session file intact.
Ardoise retries preferences that were not yet queued and reports write errors even when the window is idle.

## [0.18.1] - 2026-12-31 18:28

### Added
- **Signed updates on macOS**: Ardoise updates the installed app and keeps Rex sessions running while Ardoise restarts.
- **Signed updates for Apple Silicon**: Each stable release now includes a signed update manifest for the tested Mac disk image alongside the Linux and Windows updates.
- **Download Ardoise for Mac.** The site offers a DMG and its SHA-256 checksum for Apple Silicon on macOS 13 or later.
Apple has not notarized the app. macOS can block the first launch.

### Changed
- **Choose a download on the home page.** On a desktop, the button downloads the file for your system.
Use the arrow to choose another file. On mobile, the button opens the full list.

## [0.18.0] - 2026-12-31 07:38

### Added
- **Secure Rex connections on macOS**: Connect over secure WebSockets or use an explicit SSH endpoint with system OpenSSH and an existing known host.
- **Discover a running Rex server on macOS**: Finder launches find a private local Rex socket when there is no explicit server. Use Reconnect to try again.
- **Forward launches on macOS**: A second ordinary launch raises the window for that profile. A folder argument asks the running window to open a local terminal there.
- **Native macOS menus and unified title bar**: open settings, add a computer and manage terminal sessions from the AppKit menu. The traffic lights share the tab row by default.
- **Ardoise on Apple Silicon.** The macOS development build requires macOS 13 or later. Stable downloads cover Windows and Linux.
Use a Unix socket or a plain WebSocket to view sessions on a running Rex server.
Use Command for application shortcuts and Control for terminal input.

### Changed
- **Clearer interface text**: Shorter settings and dialogs, with more specific messages for connection and search problems.
- **Terminal drawing on Apple Silicon.** Metal now draws terminal text and backgrounds directly when the pane changes.
- **Rysana Mono in the terminal.** The shells use Rysana Mono Variable by default and keep text aligned to the terminal grid.

### Fixed
- **Startup trace**: Report the first window picture and the first picture with terminal glyphs. Keep recorded steps when the window closes early.
- **Native menu order**: macOS menu commands follow earlier input and respect dialogs and window closure.
- **Terminal text on macOS.** Ardoise now shows the contents of the connected terminal when Metal draws cached rows.
- **Setup opens on request**: On Linux and Windows, `ardoise --setup` opens Setup in the main window, including when Ardoise is already running.
- **Hide unsupported settings on macOS.** Settings and the command palette no longer offer application menu shortcuts or automatic startup at login.
- **File drops into terminals**: Drop Finder files into Ardoise to insert shell-quoted paths. Large drops prepare paths in the background. Later pastes wait for the drop, and a new drag no longer replaces an earlier drop.
- **Finder startup**: Ardoise opens from Finder when macOS supplies a launch argument.
- **Rex host validation on macOS**: The client rejects host names with an embedded NUL byte before resolving the address.
- **Connect to Rex from a Finder launch**: Add a computer from Ardoise's empty window. On macOS, the dialog explains which
server addresses work and rejects unsupported addresses before saving.
- **Rex disconnect on macOS**: The client can disconnect while a Rex peer stalls a read or a write. A partial startup reply expires within the handshake deadline.

## [0.17.1] - 2026-12-23 17:32

### Fixed
- **Opening a folder in a running terminal no longer crashes on Wayland.** Ardoise requests focus after it builds the new pane.
- **Resolve Ardoise imports in Plume.** Formula can now check the application module with its Trame dependencies when you open a source file.

## [0.17.0] - 2026-12-18 14:42

### Added
- **Terminal tab edges**: Choose rounded or straight edges for one tab or every tab in its session.
The rounded style also rounds the corner next to the sidebar.

### Changed
- **Terminal workspace.** Hosts and sessions use compact controls. Settings open on Shells with a terminal text preview.

### Fixed
- **Window titles on Linux.** Switching tabs or sessions updates the native title without closing Ardoise.

## [0.16.8] - 2026-12-17 21:58

### Fixed
- **Windows startup.** Ardoise can open its window again. Pasting from the clipboard runs without blocking the interface.

## [0.16.7] - 2026-12-17 21:37

### Fixed
- **Windows builds.** The project tool now links the thread wait and wake functions that Formula 0.23.0 uses.

## [0.16.6] - 2026-12-17 21:31

### Changed
- **Theme changes keep the terminal available.** The current fonts stay visible while a worker prepares the new fixed-width variants.

## [0.16.5] - 2026-12-16 23:23

### Changed
- **Formula diagnostics.** Builds now report all Formula diagnostics as errors in the project’s sources and tools.

### Fixed
- **Window size and button layout.** Ardoise keeps the correct window size when switching between tiled and floating modes on Wayland. Optimized AMD64 builds preserve button dimensions during layout.

## [0.16.4] - 2026-12-16 09:38

### Changed
- **Select terminal text with Ctrl+Shift+M.** This shortcut opens Mark mode instead of Ctrl+Alt+M.

## [0.16.3] - 2026-12-14 12:44

### Fixed
- **Detached tab dragging**: The preview shows the tab icon and title. Drop a detached tab anywhere in the title strip before the controls, including after the last tab. In a narrow window, the session picker can show only its icon to make room for the returning tab.

## [0.16.2] - 2026-12-13 14:15

### Fixed
- **Session icon spacing.** The hover highlight now extends equally on both sides of each icon, including at the rounded ends of the row.

## [0.16.1] - 2026-12-13 14:02

### Fixed
- **Session row highlights.** The active session has one continuous bevel in the Machined finish. Hovering over the arrow, pin or plus preserves the rim and rounded corners.
- **Session switcher.** When the sidebar is hidden, the title bar gives the session icon, name and arrow more space.

## [0.16.0] - 2026-12-13 11:37

### Added
- **Detach sessions.** Drag a session or tab from the sidebar into a separate window. Drag it back or close the window to return it.

### Changed
- **The first tab follows the terminal.** Search and sidebar actions sit beside the tabs. Opening, closing or resizing the sidebar moves the strip with the terminal.
- **Find sessions by computer.** The first computer sits closer to the search field. Sessions show a terminal count. Expand a session or search for a terminal to see its tabs.
- **Terminal tabs share the window title bar.** The active tab joins the terminal below it. A detached tab keeps its program icon, title and status dot.
- **Preview returning tabs.** Drag a detached terminal over the title bar to see where it will land. Neighbouring tabs make room. The original tab stays faint until release or cancellation.

### Fixed
- **The selected tab matches the terminal.** Main and detached windows use the terminal background and text colours. The tab opens onto the terminal without a second line or a coloured stripe.

## [0.15.0] - 2026-12-13 08:39

### Added
- **Detach a terminal tab.** Drag a tab out of the title bar to open its own window. Drag it back between tabs to choose its position. The shell and its panes keep running.

## [0.14.4] - 2026-12-12 23:14

### Fixed
- **Keep the sidebar controls inside the sidebar.** The session list and the add-host button now share the sidebar's layout scope.

## [0.14.3] - 2026-12-12 15:48

### Fixed
- **Keep the first keystrokes in the new tab.** When Classeur opens a folder, Ardoise waits for the requested terminal before asking for keyboard focus.

## [0.14.2] - 2026-12-12 15:19

### Fixed
- **Activate the terminal on launch.** Ardoise shows its window before using the activation token from a file manager. The first window now uses the token too.

## [0.14.1] - 2026-12-12 14:13

### Fixed
- **Open a local terminal** from a file manager. Ardoise uses the requested
folder even when it shows a remote computer. Use `--working-directory`
to request a folder on the first launch.
- **Keep the launch folder from Classeur.** F4 and Shift+F4 now open a shell in the requested project folder even when Ardoise has no window yet.

## [0.14.0] - 2026-12-12 12:16

### Added
- **Select visible links, paths, addresses and IDs.** Press Ctrl+Shift+U and a letter to copy. Ctrl+click a local file reference to open it at the reported line and column in VS Code.
- **Search every connected terminal.** Ctrl+Shift+R finds output in other sessions and computers. Hover over a tab to preview its latest lines without switching.
- **Follow work across computers.** Open To review for task states and elapsed times. Ctrl+Shift+J jumps to a waiting pane. Click a notification to return to a background command that took at least ten seconds.
- **Preview multiline pastes.** Ardoise asks before pasting multiple lines into a shell without bracketed paste. While reading earlier output, use the new line count to return to the bottom.
- **Navigate and resize panes from the keyboard.** Ctrl+Alt+Enter returns to the previous pane. Ctrl+Alt+Shift and an arrow move a divider. In the light theme, inactive text has more contrast.
- **Find and copy recent commands.** With shell integration, the command history shows folders, durations and exit codes. Copy a command without running it.
- **Move and reopen running terminals.** Drag tabs between sessions on the same computer. Alt-drag a pane onto a split edge. Duplicate a layout with fresh shells, or undo a recent close with Ctrl+Alt+Shift+T.
- **Organize the sidebar.** Filter computers, sessions and tabs. Pin sessions, drag rows to reorder them, and choose computer colors. Ardoise remembers the width, folded sections and disconnected computer visibility.

## [0.13.4] - 2026-12-12 08:39

### Fixed
- **Ardoise remembers each pane's text zoom.** When you return to a Rex session or reopen Ardoise, each pane keeps its zoom. Ctrl+0 resets only the focused pane.

## [0.13.3] - 2026-12-11 22:29

### Fixed
- **Built-in SSH RSA keys and Wayland pasting**: Updated to Formula `0.16.0` and the latest `trame` (`libghostty-vt` 1.1.0, pure-Formula TLS), adding RSA key authentication and `IdentitiesOnly` support for built-in SSH, fixing Wayland self-pasting under `ext-data-control`/`zwlr-data-control`, and scrolling back to the bottom on paste.

## [0.13.2] - 2026-12-10 17:18

### Added
- **Native Tailscale support and MagicDNS SSH**: Automatically resolve bare Tailscale hostnames to their MagicDNS FQDN (`*.ts.net`) and connect directly to Rex Tailscale Serve (`wss://<host>.ts.net:7297`, then port 443) without SSH. Also apply `~/.ssh/config` and OS MagicDNS resolution on Linux as well as Windows for built-in SSH.

## [0.13.1] - 2026-12-10 15:09

### Fixed
- **Tab middle-click, double-click rename, and Mark mode polish**: Fix middle-click closing tabs inside the scrollable sidebar, add double-click to rename tabs and sessions, rebind Mark mode to Ctrl+Alt+M, and clear the selection after copying.

## [0.13.0] - 2026-12-10 14:38

### Added
- **Mark mode (Ctrl+Shift+M)**: Move a keyboard cursor over the terminal grid, scroll automatically at the viewport edges, select with Shift+arrows or Space, and copy with Enter. Also available from the pane context menu.

## [0.12.2] - 2026-12-09 21:21

### Fixed
- **Update progress and notifications outside Settings**: Show the update button, download progress bar, and restart button in the title bar, and show clickable notifications when an update is available or ready to restart.

## [0.12.1] - 2026-12-09 20:31

### Fixed
- **High-contrast terminal search highlights.** Replaced the translucent overlay with opaque gold/orange match backgrounds and crisp black text (bold on the active match) so search matches stay legible on both dark and light themes.

## [0.12.0] - 2026-12-09 20:20

### Added
- **Terminal search, pane zoom, tab shortcuts, file drop, copy last output, and host editing.** Added scrollback and screen search (`Ctrl+Shift+F`, match highlights, `Enter`/`Shift+Enter` and `F3`/`Shift+F3` navigation), split-pane zoom (`Ctrl+Shift+Z`), `Alt+1`–`Alt+9` tab jumping, `Shift+Home`/`Shift+End` scrollback navigation, file drag-and-drop with shell quoting, copy last command output (`Ctrl+Shift+O`), `Ctrl+Shift+L` clear shortcut, and in-place host editing plus immediate reconnect (`Reconnect now`) in the host context menu.

## [0.11.4] - 2026-12-09 18:44

### Fixed
- **Windows hostname resolution for built-in SSH.** Built-in SSH on Windows now resolves hostnames via `GetAddrInfoW` (after applying `~/.ssh/config`), so Tailscale MagicDNS short names (like `workhorse` and `house-desktop`), local DNS search suffixes, and `hosts` entries connect cleanly.

## [0.11.3] - 2026-12-09 18:33

### Fixed
- **Windows named pipe `peer_credentials` authentication.** Ardoise now opens Windows Rex named pipes with `SECURITY_SQOS_PRESENT | SECURITY_IMPERSONATION` and sends an initial 0-byte write so `rex server`'s `ImpersonateNamedPipeClient` identifies the local user instead of returning `403 Forbidden`.

## [0.11.2] - 2026-12-09 17:40

### Fixed
- **Windows local Rex named pipe lookup and installer logo.** Fixed the UTF-16 error check in `current_user_sid` (which caused Windows to skip `\\.\pipe\rex-<SID>`), added `ERROR_PIPE_BUSY` retry, and wired Ardoise's 256 px PNG logo into the installer dialog.

## [0.11.1] - 2026-12-09 17:07

### Fixed
- **Local Rex server detection on Windows.** Ardoise now connects to the per-user Windows named pipe (`\\.\pipe\rex-<SID>`) used by `rex server`, and normalizes `npipe://` endpoints in `REX_SERVER` or explicit host addresses.

## [0.11.0] - 2026-12-09 17:00

### Added
- **Built-in SSH client and per-host SSH transport.** Remote Rex connections over SSH now use Ardoise's built-in pure-Formula SSHv2 client (`std:net/ssh`) by default on Linux and Windows, multiplexing control and terminal streams over one connection without spawning `ssh` or binding local ports. You can switch between Built-in and System SSH globally in Settings (`ssh.transport`) or per computer in the Add a computer dialog and host context menu.

## [0.10.1] - 2026-12-09 16:33

### Added
- **SSH tunnels on Windows**: connect to ssh:// and bare-hostname Rex servers on Windows using built-in OpenSSH local loopback forwarding.

## [0.10.0] - 2026-12-09 12:51

### Added
- **Clickable plain-text URLs**: auto-detect http, https, ws, wss, and file URLs in terminal output, underline them on Ctrl+hover, and open them on Ctrl+Click.
- **Resizable and collapsible sidebar**: drag the sidebar border to resize width (or drag past the collapse threshold to fold it), toggle it from the title bar, auto-collapse/expand on narrow windows, open a new tab directly from each session row, and reset pane zoom from the title bar pill.
- **Collapsible sidebar tab tree**: each session in the sidebar expands to show its open tabs with colored brand icons, status dots, and brand-colored active guide bars.
- **Colored tab brand icons, status dots, and sidebar polish.** Tabs now show crisp vector brand icons (`claude`, `pi`, `opencode`, `codex`, `gemini`, `nvim`, `hx`, `ssh`, `git`, `nix`, `cargo`, `formula`, `python`, `docker`, `btop`), a brand-colored bottom bar on the active rectangular tab, and separate colored status dots on both tabs and sidebar sessions.

### Changed
- **Pure-Formula HTTP and WebSockets**: updated Trame to f181df6f and dropped the libcurl runtime dependency on Linux.

### Fixed
- **Cleaner startup frame**: wait for the focused pane snapshot before building its terminal widget so no empty cursor or transient scrollbar flashes during initial connection.
- **High-contrast terminal selection**: invert cell foreground and background colors when selected (and disable faint dimming on selected text) instead of drawing a flat tinted gray highlight.
- **Zero-seam block elements and cell fills**: integer-snap grid origin, row top, and cell bounds, and merge consecutive horizontal block characters so adjacent cells never show 1 px seams.
- **OpenCode and startup session logos**: match NixOS-wrapped binaries and terminal titles (including OpenCode), and asynchronously probe all session tabs on startup so sidebar icons restore after reopen without blocking.
- **Seamless block-drawing characters**: Unicode block elements (U+2580..U+259F) render as pixel-aligned geometry with no feathering seams between rows (such as fastfetch logos).
- **Runtime libcurl on NixOS**: package `curl.out` in the Nix runtime library path so `wss://` remote hosts work without failing on missing libcurl.
- **Eliminated hairline seams between terminal rows.** Cell background fills now draw with `soft = 0` on integer pixel boundaries so full-screen apps like `nvim` render solid backgrounds without dark horizontal lines between rows.
- **Smooth session switching, resize scroll lock, and last-session restore.** Snapped the terminal scrollbar to the current row on the first frame of a session switch so it never flashes at the top, kept scroll position anchored during window resizes instead of scrolling up, and persisted the last focused host and session across restarts.
- **Remote computers over SSH and NixOS 26.11 / Trame upgrade.** Added native `ssh://[user@]host[/socket]` tunnel support and automatic SSH fallback for bare hostnames so adding computers whose Rex server listens on `/run/rex/server.sock` connects immediately, refreshed terminal fonts when system text faces change, and upgraded to Formula v0.14.1, Trame `0f08893c`, and NixOS 26.11.

## [0.9.0] - 2026-12-07 06:48

### Changed
- **Formula v0.8.0 and Trame v0.383.0**: updated the Formula compiler toolchain and the Trame UI toolkit to Formula v0.8.0 and Trame v0.383.0.
- **Formula and Trame runtime**: Ardoise is now built in Formula on Trame (`ext/gui_toolkit`), keeping all features, Rex sessions, multi-host support, libghostty-vt emulation, and Linux and Windows backends.

### Fixed
- **Tab switching, terminal resize, Add a computer, and no-local-server startup**: fixed black screens when switching tabs or sessions, fixed terminal resize races and clipping, replaced Add a computer with a two-field dialog (Host and optional Name) with OS hostname resolution and local persistence, and added a clear empty state with a direct Add a computer action when no local Rex server is running.

## [0.8.0] - 2026-12-03 06:36

### Changed
- **Native Vulkan and Direct3D 12, hover tooltips in settings, and smaller Linux binaries (`gui_toolkit` v0.375.0).** Rendering now uses native Vulkan on Linux and Direct3D 12 (with Vulkan fallback) on Windows instead of `wgpu-native`. Settings show each option's description in a 500 ms delayed hover tooltip on its name instead of an inline paragraph. Linux binaries are smaller via `-Wl,--gc-sections`, and builds reuse the toolkit's prebuilt `gt_native` archive.

## [0.7.0] - 2026-12-01 12:54

### Changed
- **The caret glides, panes zoom further.** The caret of a field slides to its new place (Settings › Appearance › Caret), a pane zooms from x0.25 to x8, and the About box shows the logo.

## [0.6.0] - 2026-12-01 10:37

### Added
- **rex open opens here.** A link that rex open sends from a terminal, on this computer or another one, opens in your browser; it works as $BROWSER for sign-in pages. A link that is not a web page asks first.
- **A menu on each tab.** A right click on a tab makes a new tab, renames it, closes it or closes the other tabs; a middle click closes it. A refused close or rename says why in the status bar.

### Fixed
- **A new session, tab or split is never lost.** Asked while a computer is unreachable or while its connection drops, it is made once the computer is back, and only once.
- **Text stays on its cells.** Letters, underlines, links and the cursor line up again: the default face drew narrow spaces and letters of two widths, so words shrank and fish's suggestions drifted away from what you typed.

## [0.5.0] - 2026-12-01 09:59

### Added
- **Every computer in one window.** A side panel lists this computer and each computer of Rex's host list, with its state and its sessions; a click opens a session wherever it runs. Add a computer by its name and its addresses (a Tailscale name, host:port, or a forwarded socket), or remove one from its menu. Ctrl+Shift+B shows or hides the panel.

### Removed
- **The sessions.hosts setting and ardoise attach.** Other computers come from Rex's host list, which every device and the rex command line share.

### Fixed
- **Ctrl+Shift+K switches sessions again.** Before, the key did nothing.
- **Tabs show what their programs do.** A tab takes the title its program sets, else the name of the program in the foreground, with its icon (an agent such as claude, an editor, ssh). The bell, desktop notifications, copies to the clipboard, exit codes, progress and OSC 7501 statuses reach the window again.
- **Split right and split down work.** Before, the server refused each split, and nothing showed. A refused action now says why in the status bar.
- **Fast typing and pastes arrive in order.** Before, characters typed quickly could reach the shell swapped, as in ech'yo for echo.
- **Ctrl+Alt+Shift+D opens the debug window again.** Before, the shell with the keyboard took the key.
- **Coming back from the settings keeps the position in the scrollback.** Before, a pane scrolled back into its history jumped to the top of it when you closed the settings.

## [0.4.0] - 2026-11-30 20:40

### Added
- **Binary cache for `nix run`**: `nix run github:sachahjkl/ardoise` downloads the built program from https://cache.froment.software instead of building it.

### Changed
- **Paper Mono in the shells, and a font picker.** The shells now use Paper Mono by default. Settings › Appearance › Text chooses another monospace face and its OpenType features. Drawing a frame costs less work on the graphics card.

### Fixed
- **Tabs, splits and sessions update live.** Ardoise now unwraps Rex's event envelope (including `session_event`), so creating, closing, splitting or renaming tabs and sessions shows up in the window right away instead of waiting for a restart.
- **A shell at the first start.** Ardoise no longer opens on a blank pane: the colours it sends to Rex were malformed and made the server drop the connection, and a pane whose output stream ends now opens a new one.

## [0.3.0] - 2026-11-28 15:57

### Changed
- **Native Rex client.** Ardoise now connects directly to your Rex server (`rex.control.v1` and `rex.data.terminal.v1` with Ghostty snapshot streaming) instead of running its own duplicate shell server. Right-click the session button or open the palette to rename (`session.set_label`), create, or end sessions.

### Fixed
- **Generalized Ctrl+K palette, About modal, instant zoom rewrap, and split scroll position.** `Ctrl+K` now opens the full command palette (commands, sessions, and settings) while `Ctrl+Shift+K` or the session button filters sessions; About Ardoise opens the shared About modal with built-in What's new; zooming rewraps immediately on the same frame without lag; splitting a pane preserves the existing pane's scrollback position instead of jumping to the top.

## [0.2.0] - 2026-11-28 14:22

### Added
- **Ardoise, a terminal that keeps your shells alive.** Sessions hold tabs, tabs hold panes split right or down; Ctrl+K
switches sessions and makes a new one from the same field. The shells live in ardoise's server: close the window and
open it again, and every pane comes back with its screen and all its history; `ardoise attach ssh://user@host` opens
another computer's sessions over SSH, and the computers of the settings are in Ctrl+K's list. Two windows on one pane share it at the smaller one's size. A tab shows what its
programs say (a build's progress, an agent waiting for an answer, a command that failed); the taskbar's button shows the
progress and asks for attention. The kitty keyboard protocol and its images, hyperlinks (Ctrl and a click), the remote clipboard
(OSC 52, writes only), notifications (OSC 9 and 777), synchronized output, light and dark reports (told again when the theme changes), styled and coloured
underlines, wide characters, and programs that come back after a restart (OSC 7577) when a rule of the settings trusts
them. A command line and a JSON API: `ardoise ls`, `new`, `run --wait`, `capture`, `send`, `kill`, `events`,
`api list|describe|call`, each on another computer with `--host ssh://user@host`. A neutral `Terminal` theme by default (true near-black ground and classic xterm ANSI colours, with a light version), with the slate `Ardoise` theme and the toolkit's themes selectable in Settings. In English and in French; it installs itself and updates itself.

[0.18.4]: https://github.com/sachahjkl/ardoise/releases/tag/v0.18.4
[0.18.3]: https://github.com/sachahjkl/ardoise/releases/tag/v0.18.3
[0.18.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.18.2
[0.18.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.18.1
[0.18.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.18.0
[0.17.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.17.1
[0.17.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.17.0
[0.16.8]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.8
[0.16.7]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.7
[0.16.6]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.6
[0.16.5]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.5
[0.16.4]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.4
[0.16.3]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.3
[0.16.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.2
[0.16.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.1
[0.16.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.16.0
[0.15.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.15.0
[0.14.4]: https://github.com/sachahjkl/ardoise/releases/tag/v0.14.4
[0.14.3]: https://github.com/sachahjkl/ardoise/releases/tag/v0.14.3
[0.14.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.14.2
[0.14.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.14.1
[0.14.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.14.0
[0.13.4]: https://github.com/sachahjkl/ardoise/releases/tag/v0.13.4
[0.13.3]: https://github.com/sachahjkl/ardoise/releases/tag/v0.13.3
[0.13.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.13.2
[0.13.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.13.1
[0.13.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.13.0
[0.12.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.12.2
[0.12.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.12.1
[0.12.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.12.0
[0.11.4]: https://github.com/sachahjkl/ardoise/releases/tag/v0.11.4
[0.11.3]: https://github.com/sachahjkl/ardoise/releases/tag/v0.11.3
[0.11.2]: https://github.com/sachahjkl/ardoise/releases/tag/v0.11.2
[0.11.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.11.1
[0.11.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.11.0
[0.10.1]: https://github.com/sachahjkl/ardoise/releases/tag/v0.10.1
[0.10.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.10.0
[0.9.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.9.0
[0.8.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.8.0
[0.7.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.7.0
[0.6.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.6.0
[0.5.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.5.0
[0.4.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.4.0
[0.3.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.3.0
[0.2.0]: https://github.com/sachahjkl/ardoise/releases/tag/v0.2.0
