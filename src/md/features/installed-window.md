# Installed terminal window proof

The macOS 26 runner opens the supplied installed Ardoise bundle through LaunchServices.
Trame waits for the application's ready frame, confirms that WindowServer shows it, saves the PNG and checks exit status.
Ardoise clears readiness for each main-window build. During the draw, the terminal can mark that same picture
ready for Metal to submit. The draw must include a visible glyph from the loaded pane of the current connection.
The drawn box must hold keyboard focus in the main window's current build.
Clear readiness again after the frame. Each candidate must earn readiness from its own draw.

Only a launch with Trame's valid test nonce and readiness flag can keep the host drawing candidates.
A submitted command buffer can remain scheduled until Trame drops the candidate.
While a visible main-window draw qualifies and Trame reports no match, ask the host to settle another frame.
This keeps the normal drawable pacing. The proof never scans pane contents or waits for the GPU on the interface thread.
Check the first launch and two later launches with fresh profiles. LaunchServices can keep the bundle registered
between runs. Each run must prove its own visible terminal and exit normally.

Trame draws the terminal rows directly with Metal. Keep the retained rows and the normal glyph atlas in this test.
The draw callback can record a glyph even if Metal omits the retained row.
Rex first confirms the exact fixture text in the active terminal.
Then check the WindowServer capture for a line of glyph strokes in the terminal.
Exclude the title, sidebar and pane controls. A cursor alone cannot pass.

The workflow uses Trame to package and check the ad hoc signature and the macOS 13 deployment target.
Copy the app from the final disk image into a private directory. Verify the copied signature before launching.
Keep the disk image and `connected.png` only after a normal application quit. Neither image installs into `/Applications`.

Run one Rex foreground server with the Apple Silicon helper from the verified Rex bundle.
Pin the official Rex download by version and SHA-256. Verify the digest before mounting the image read-only.
Detach both mounts on failure and success. Never remove a directory tree while a disk image is mounted inside it.
Use a private short Unix socket and fresh HOME, TMPDIR and XDG directories. Pass an empty Rex configuration.
Check status with autostart off, an explicit private address, and no `REX_SERVER`, before and after starting Rex.
Use a socket name with a space and non-ASCII text. Before creating the only session, require the live status JSON
to identify that exact socket and the foreground child. The Linux opt-in proof stops after this check without opening a session.
Rex exposes an explicit server selector but no verified way to redirect the Darwin CLI's implicit local selection
into the fixture. The proof never asks the real helper for its default server, even with an isolated profile.
Pass the private HOME to Rex as a terminal environment option. Use a plain shell that prints the marker only
if its HOME equals the private path exactly. Keep the terminal open for capture before launching Ardoise.
The witness reads HOME and leaves the process environment intact.

Launch Ardoise with a fresh profile and disable update checks. Pass the live endpoint with `-S`.
Set `REX_SERVER` to a different missing socket in the fixture. The app must use the argument and bypass implicit discovery.
Pass the profile through Trame's explicit LaunchServices environment. The runner must leave DevTools disabled.

The tool owns the foreground Rex process from spawn through reap. Ask it to terminate, then force termination if it does not exit.
Remove the fixture directory after closing that process. This applies when setup, capture, launch or the ready check fails.
The installed app and its capture are the only outputs outside the fixture.

Headless tests cover discovery refusal and retry, instance forwarding, transport refusal and cleanup separately.
Require the exact positive test count for each filter. Formula can exit successfully when a filter selects no tests.

Run the headless transfer and selection tests before unmounting the same verified Rex bundle.
Enable live Rex on Darwin only with an explicit helper. Give each test a new short socket, profile and empty Lua
configuration. Use the actual control and terminal streams for both message orders and for the transferred shell.
Set the terminal command and environment when creating each shell. Rex can use the account's default shell and
its login files even when its server starts with a private HOME and SHELL. Use `/bin/sh -i` directly with login
disabled and remove shell startup variables in the block environment.
Use one layout builder for every shell creation. Each connection can supply a builder before its worker starts.
Only the fixture maps its private endpoint to its HOME. The default builder keeps Rex's shell and directory options.
Require a terminal witness from the private shell as well as a positive test count. A missing helper, refused
connection or skipped live path cannot pass. On a trap or interrupted run, stop the owned foreground helpers
before detaching the image. Keep the signed app proof independent of the headless tests.

The fixture can see the socket between Rex's bind and chmod. Within the existing startup deadline, wait if the
socket belongs to the runner and has only owner permission bits. Refuse other file types, owners and permission
bits immediately. Request Rex status only when the socket has mode `0600`. Use a real Unix socket in the headless
test to check both sides of chmod without relying on process scheduling.
