# macOS client

Trame owns the AppKit window, native menus and Metal presentation. The default title row is unified with the window.
Trame places the traffic lights and reserves their space. The sidebar search stays below the unified row so the
traffic lights do not reduce its width. The System title bar preference keeps the native title bar separate.
Close Window and Quit disconnect the client. Rex keeps its sessions. An ordinary launch uses Trame's per-profile
instance service. The second process exits after forwarding its request. If the owner does not respond, the second
process reports the failure and exits. Explicit `-S` launches keep separate windows. Acknowledge a request only after
the window's post queue admits it. Reserve Rex replies before sending the request so a full ring cannot lose the
result. On close, the interface closes post admission before any worker is joined.
AppKit still handles native completions during the [shared shutdown](../README.md#threads).
The shared budget gives a cancelled Rex connection or handshake time to unwind and leaves time for profile writes.
If the worker cannot start, report the failure and exit with the remaining state intact.
Close detached windows before the main window so the renderer lives through their teardown.
Keep the profile lock until the windows and their profile writers close.

Ardoise uses the disk image on macOS and refuses Setup there. On Linux and Windows, a first launch or a
forwarded request marks Setup pending and wakes the main window. The owner takes the request inside its next
build, before updating the dialog. Trame needs that build's state and view scope. The startup offer still reads
installation facts on a worker; an explicit request does not wait for those facts or retry if the owner refuses it.
If the window closes first, discard the request. Close post admission and detach the installer on the interface
thread. Release its logos before the renderer. The worker finishes the same installer object.
Start an installed copy only after releasing the profile lock.

On Apple Silicon, the standard updater follows the signed DMG release for Ardoise. Trame checks whether
the running bundle can accept updates and replaces the whole bundle on its worker. Setup has no role in this path.
After installation, the badge and Settings can request a restart. The shutdown worker releases the instance and
closes the old profile before reopening the bundle with Launch Services. Rex retains the terminal sessions.
Cancel the restart if the final preference save fails.
Save the current session on close. Keep an explicit `-S` argument on restart so the new client reaches the same server.
The Trame pin must provide the `macos-arm64` feed, bundle installation and Launch Services relaunch.
Check the full update on Apple Silicon with a writable installation and a private Rex session.

The native menu and the fallback button use Ardoise's action registry for labels, state and dispatch.
Hide the fallback button only after Trame accepts the model. Publish outside the frame build.
The main Host dispatches each command between complete builds, after earlier input and before later input.
Recheck the window and action state on delivery. Retire its queued commands after an accepted close.
AppKit owns the standard application, window and editing items, including in detached terminals.
Pane zoom uses Command-Option-Z because the native Edit menu sends Command-Shift-Z for Redo.
Trame reads the current Ardoise keymap for native equivalents, including custom bindings. If AppKit owns the
shortcut or cannot represent it, the menu item stays clickable and the binding stays in the interface.
Recheck action state before dispatch because it can change after AppKit queues a command. Creating a session,
tab or split requires a ready Rex connection. A fresh profile can still open Add a computer from the File menu.
Rex commands enter the existing sender queue. The sender creates idempotency keys so menu dispatch does not
request system randomness on the interface thread.

Trame sets Ctrl for both Command and Control and marks Command with `Event.super`. With terminal focus, Command
belongs to the application or its native menus. Physical Control belongs to the terminal. The native Edit menu
uses the same Command path as keyboard events. Text fields retain Trame's normal editing behavior.

Headless shortcut tests inject a Command press and release through the window's input queue. A plain test key
with Ctrl represents physical Control on macOS and reaches the focused terminal. Keep shell keys on that path.
Return to the previous pane uses Command-Option-Return. Control-Option-Return stays with the terminal.

Ardoise uses the same Rex control and data protocols as on Linux and Windows. The client does not start Rex or
create a shell on a plain Finder launch. Rex still decides which requests the connected user can perform.

Trame removes the LaunchServices process serial number before setup and option handling.
Ardoise separates option values before Trame scans for setup commands. A folder named `--setup` stays a folder.
The server override and early commands then use the same path as terminal launches. The root working directory from
LaunchServices carries no folder intent. An explicit `--working-directory /` still requests a shell in the root.
A launch without a folder raises the current window. A folder belongs to the local Rex connection, even if the window
shows a remote computer. Preserve the path as one argument and raise the window after the requested pane takes focus.
If the connection or request fails, raise the window with the error. A minimized window waits without taking focus
while the folder request connects. Instance delivery wakes the owner again because post delivery follows the model
update in a frame. Trame acknowledges delivery to the instance;
the Rex result appears in that instance's window.
A folder request that loses its connection reports the failure. It does not create a shell on a later connection.

The first profile owner can [discover a running Rex server](mac-discovery.md) on its connection worker.
An explicit server argument takes priority over the environment. Both take priority over discovery.
If no endpoint is found, the connection stays offline until the user chooses Reconnect.
The window shows saved servers and offers Add a computer while the local connection is offline.
A worker validates and saves new addresses, then connects. See [Rex transports](mac-transports.md) for supported
addresses and authentication. Ordered fallbacks belong to one saved host. Pane streams use the active control
connection's dial endpoint and do not try other endpoints with its tickets.
After a disconnect, the next control gets a fresh pane state and a fresh server identity.

The first-window test submits through the visible field and button. An edit clears the previous validation
message and moves the button. Wait for the new layout before resolving the click position. A visible button
in the preceding layout can still carry its old coordinates.

Headless windows can reopen on a test thread that has already drawn a frame. They render to an offscreen Metal
target without a software device. The headless startup path skips the installed app's filesystem setup and
AppKit startup worker.

Use the system resolver and socket ABI on the connection workers. Bound the socket connect and the handshake.
System name resolution has its own timeout. Idle sessions stay attached until the peer closes the stream or the
client disconnects.

An installed-window test marks the window ready before presenting a frame with keyboard focus and a loaded pane.
This keeps early chooser frames from replacing the connected frame expected by the fixture.
