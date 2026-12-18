# Sessions, tabs and panes

The server owns the model; every window shows it. A **session** (a project) holds **tabs**; a tab holds a binary tree
of **panes** (a split is an axis, right or down, and the first pane's share); a pane is a pseudo-terminal and the
reference terminal fed by it.

## Decisions

- **A launch folder belongs to the local computer.** Resolve it in the launching process. Send it as data to the
  window and to Rex. Never type a command into an existing shell. Wait for the local session list before choosing
  between a new tab and the first shell. An explicit folder overrides session restoration. A normal first launch
  from home restores the workspace. A second launch always requests a local tab.

- **One terminal strip.** The active tab joins the terminal surface. A detached tab keeps its title,
  program icon and status dot in the same compact caption. Its title replaces the repeated window heading.
  The caption owns the only baseline. The active tab interrupts it. A tinted folder shows the return position.
  Use the shared Trame drag card with the program icon and title. Keep the pointer grip from the pressed label.
  Do not capture terminal output or caption pixels. Keep the terminal background opaque and fade the source label.
  The selected title and shell icon use the terminal foreground, independent of window focus.
  Keep brand colours in the icon. The selected tab and the full return preview use the folder shape without a stripe.
- **Tab edges belong to the terminal strip.** Straight edges are the default. The selected tab sets the strip's shape;
  rounded corners use a radius of 0.45 em. The return preview uses the dragged tab's shape.
  At the sidebar, the terminal frame follows the rounded shape. The turn fits inside the terminal's top padding.
  The strip leaves room for the turn before the first tab's foot. A window without the sidebar has no divider to join.
  A session choice also applies to new tabs and clears the choices
  for existing tabs, including detached tabs. An individual choice follows the Rex window ID across sessions and
  windows. This computer stores the choices by host and full Rex ID, with distinct keys for sessions and tabs.
- **A native window is a place to draw one tab.** Keep its host, session and tab IDs across model changes.
  A detached session owns its entire strip and draws its selected tab. Only one window sends each pane's size.
  Keep the session grip and terminal tabs in one caption. The selected tab uses the same terminal colours as the main window.
  Keep the same stream and terminal view even when
  the main window switches sessions. Closing the extra window returns the tab to its place in Rex.
  A returning tab can land across the full height of the title bar, up to the window controls.
  The space after the last visible tab selects the final gap. An empty strip offers one gap.
  Resolve the gap to a Rex neighbour before moving the tab. A drop on another session still transfers the tab through Rex.
  Keep the source in place until release. If the slot fits, draw the tinted tab and displace the tabs and add button.
  If the slot needs more space, show only the session picker's icon for the rest of the drag.
  Base that choice on available width. Keep tab widths and gap positions independent of pointer movement.
  Keep the tab and add button hit boxes in place. If the slot still does not fit, keep the floating drag card visible.
- **Move the running terminal, not a copy.** Rex changes window order, transfers windows between sessions on one
  server and moves blocks beside an anchor. A drag retains IDs, never pointers into a replaceable model. Alt-drag
  leaves normal terminal selection and mouse reporting alone. Sidebar rows and title tabs can open windows.
  A transfer preserves block IDs but ends the old session's data stream. Reattach through the new session and
  route subsequent input through that session, even if the user typed in the old one.
  The shell can replace a command title with a short prompt during pointer movement.
  Click or start a transfer on the fixed leading part of the tab. Check the drag before waiting for Rex.
  When switching tabs, wait for the requested ID and its output. A loaded pane can still belong to the previous tab.
- **A close and a duplicate have different lifetimes.** Rex holds undoable closes briefly for this client.
  Undo restores the original programs. Duplication starts fresh shells in the same folders and reproduces the
  split tree. It never replays input. Only the server knows whether a close can still be undone.
- **Return to the previous pane.** Remember the last two distinct focus destinations, including their computers.
  Resolve the destination against the current model when navigating. A missing pane must not select a neighbour.
- **One split, two controls.** Keyboard resizing moves the nearest matching divider in the focused pane's ancestry.
  It uses the same bounds and server call as dragging and double-clicking the divider.

- **The model is the server's, the window draws it.** Every change (a tab opened, a split, a title, a status) sets a flag;
  the broadcaster sends the whole model as one event a few milliseconds later. A few hundred bytes per pane: simpler and
  safer than a stream of patches, and coalesced under a flood of titles.
- **A pane ends with its program** (unless run with keep or wait): its tab closes with its last pane, its session with
  its last tab. The server ends after a while with no session and no client.
- **A new pane starts in the folder of the pane beside it**: what its program said (OSC 7), else what the system says of
  its foreground process, else where it started.
- **A spare shell.** The server keeps one shell started ahead in the home folder; a new pane there takes it (its size
  given at once, SIGWINCH redraws the prompt), and another spare starts in the background. A new tab shows its prompt in
  the frame after the key.
- **On disk**: state.json in the state folder (0600), written a second after a change and at the end: the sessions, their
  tabs and layouts, each pane's folder and title, its resume command. A server started again brings them back: each pane
  is a shell in its folder; a resume command trusted by a rule is typed into it.
- **Text zoom follows the Rex block.** A view can disappear when the user changes sessions. The full Rex block ID
  identifies the same pane when the window reconnects or reopens. A new block starts at the default zoom.
  Trame stores the zoom on this computer. Resetting the zoom removes the entry. Maximizing a split remains temporary.

## State machines

- A pane: started → running → exited (its waiters answered) → gone (out of its tab). A kept pane stays exited until
  closed. A spare: started → taken (it becomes a pane of a tab) or ended with the server.
- A session: alive while it has a tab.
- The server: listening → stopping (server.stop, the idle end, a signal) → ended (state written, panes hung up).
