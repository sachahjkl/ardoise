# Installed terminal window proof

The macOS 26 runner opens the supplied installed Ardoise bundle through LaunchServices.
Trame waits for the application's ready frame, confirms that WindowServer shows it, saves the PNG and checks exit status.
Ardoise clears readiness for each main-window build. During the draw, the terminal can mark that same picture
ready for Metal to submit. The draw must include a visible glyph from the loaded pane of the current connection.
The drawn box must hold keyboard focus in the main window's current build.
Clear readiness again after the frame. The proof never scans pane contents or needs a second picture.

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
Use a plain shell that prints a marker and waits for input. Confirm that Rex can capture the marker before launching Ardoise.

Launch Ardoise with a fresh profile and disable update checks. Pass the live endpoint with `-S`.
Set `REX_SERVER` to a different missing socket in the fixture. The app must use the argument and bypass implicit discovery.
Pass the profile through Trame's explicit LaunchServices environment. The runner must leave DevTools disabled.

For the diagnostic run, compare the first launch with two launches of the same installed bundle.
Each launch uses a new Rex server, profile and destination. Each must pass the complete check.
Only the diagnostic branch applies the Metal probe to the pinned Trame source on the isolated Mac.
Verify both Git trees. Keep the same packaged process, comparison thresholds, deadlines and exit requirements.
Correlate the application stages with the last sample counts and the candidate outcome from the capture worker.
Print the first observation of each diagnostic stage from a private file on both success and failure.
The stage numbers give observation order. The build numbers distinguish separate UI builds.
The stages separate launch and native window events from the Rex model, pane load, font, keyboard focus and glyph draw.
The last stages distinguish a ready draw, consistent cached geometry and Metal accepting that picture for submission.
Metal's presentation feedback concerns the window as a whole. It does not identify the ready picture.
These stages do not prove that WindowServer matched the picture or that the retained rows appeared.
The existing capture, terminal pixel check and exit status still provide that proof.
The interface only records stages. Workers write the diagnostic file. The report contains no terminal or profile data.

The tool owns the foreground Rex process from spawn through reap. Ask it to terminate, then force termination if it does not exit.
Remove the fixture directory after closing that process. This applies when setup, capture, launch or the ready check fails.
The installed app and its capture are the only outputs outside the fixture.

Headless tests cover discovery refusal and retry, instance forwarding, transport refusal and cleanup separately.
Require the exact positive test count for each filter. Formula can exit successfully when a filter selects no tests.
