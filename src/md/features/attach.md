# The window: a client of the server

The window owns no shell. It connects to the server (starting it when none answers), subscribes to its model, and
attaches to the panes of the session it shows. Rendering and key encoding are local; the server owns the PTYs.

## Decisions

- **Three threads, the interface never on the socket.** The connection's thread connects, retries with backoff, and
  re-attaches the panes from their offsets after a loss. The client's reader parses each pane's bytes into its screen
  (termview's `screen_feed`) and swaps the model. A sender thread writes what the interface asks (keys, sizes, requests)
  from an atomic inbox. The sender reverses each batch to keep the submission order.
- **One wake per burst.** The reader posts a wake to the interface once (`wake_owed`); the frame that runs takes it back.
  A flood of a hundred thousand blocks costs as many frames as the screen shows, never more.
- **Attached early.** The first model arrives on the reader before the window's first frame; the panes of the session's
  active tab are attached at once, at an estimated size, so that the first frame finds their screens filled.
- **Every tab of the session shown is attached.** A session change marks the connection for reconciliation.
  The window applies the change before its next build. Detached windows keep their panes attached.
- **A new session needs both the reply and the model.** Keep the requested session while the model does not know it.
  Schedule pane reconciliation when the selection arrives after the view. Keep the requested block's focus.
  An explicit selection supersedes an earlier shell request, even when it raises a detached window.
  A folder launch records that order when it enters the queue, before it waits for the local connection.
  Rex creates the requested tab without changing focus. Request its selection only if the create request still owns
  the selection when its block arrives. Give each accepted creation its own selection order, including a queued
  folder. Wait for Rex's view to report the new tab as active before showing it.
  Bind a split and an undo to the selection and control that requested them. A late reply can report the result,
  but cannot move the keyboard. A split asks for focus only after its reply still owns the selection.
  An earlier view still names the previous tab. Showing the new tab before confirmation lets that view reverse the
  pane history. A superseded folder launch does not raise the main window.
- **A later choice takes priority over an in-flight focus request.** Apply an explicit tab choice locally at once.
  Per session and model generation, send one request at a time and keep only the latest unsent choice. Use the
  existing bounded Rex call on a worker; the terminal write lane does not wait for focus. A request takes its
  generation from the displayed model, so replacing the control cannot make an old target valid again.
  Keep the main window's choice until a Rex view reaches the revision in its reply. A refusal only restores the
  view for the same host, control and session. A detached tab selects its pane locally so it cannot change the
  shared active tab behind the main or detached session window. A detached session still publishes its own selection.
  A replaced, closed or refused request releases its confirmation. On reattaching a session, claim the detached
  window's selection before the main window reads the model. A late reply to its former selection cannot restore it.
- **Reader shutdown follows stream ownership.** A pane keeps its stream if a close worker cannot start.
  The connection's shutdown worker closes retained streams before it retires the panes.
  Once startup attaches the local connection to the host list, the app must stop that connection before it
  frees the list, even if the first window fails to open.
- **Search and clipboard output use snapshots.** A worker reads the terminal history. The search keeps its last
  snapshot until the worker publishes a new one.
- **A pane's size is laid out once before it is told.** A box new in a frame has no layout: the grid keeps its size
  until its box was laid out, and requests a follow-up frame when fresh so the laid-out rect is fitted immediately.
  In `draw_view`, if the laid-out rect changed on the current frame, the grid fits before clipping and drawing so window
  or split resizes have zero one-frame clipping lag.
- **Ordered, coalesced resize lane.** Rex runs block methods concurrently, so two `com.superlogical.terminal.resize`
  calls in flight can arrive out of order, and `session.own_block` must complete before resizing. Each pane keeps one
  resize in flight at a time, claims ownership first when not yet owned (reset on reconnect), and coalesces intermediate
  sizes during a drag into one follow-up call. If an initial snapshot arrives after the UI already fitted a newer size,
  the pane keeps and applies its laid-out size instead of reverting to the snapshot's stale size.
- **The window's keys never reach a pane**: a key of the actions' table is left to the interface; the others go to the
  pane with the keyboard, the pointer to the pane under it or holding a press.
- **Ctrl+K is the sessions' switcher** (the owner's choice; Ctrl+K is readline's kill-line in a shell, which Ctrl+U and
  Ctrl+W cover): the toolkit's palette opened on ardoise's sessions source; a name no session has makes one.

## Tests

`src/app_test.fm` runs off screen with a Rex server in the test's folder. It checks prompt rendering, key echo,
keyboard focus after a split, and tab switching. A fixture worker starts the server, waits for its control socket,
and stops it at cleanup. The test runner joins the worker outside a frame because it also drives the interface.
On Apple Silicon, require the mounted Rex helper to echo input in the selected terminal after a late duplicate
confirmation and after reattaching a session. Checking the selected tab alone misses input sent to its old pane.
`src/shots_test.fm` (opt-in) draws the README's pictures.
