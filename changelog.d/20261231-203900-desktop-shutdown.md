type: Fixed

**Keep closing responsive.** The main window and detached windows leave the screen before Ardoise waits for
disconnect and saves the selected session. Ardoise processes native completions while it waits.
One 30-second limit also covers native window destruction. If Ardoise cannot save the session or
preferences, it reports the failure and cancels the restart, including a launch of the installed copy. A failed
session save leaves the previous session file intact.
Ardoise retries preferences that were not yet queued and reports write errors even when the window is idle.
