# The window: a client of the server

The window owns no shell. It connects to the server (starting it when none answers), subscribes to its model, and
attaches to the panes of the session it shows. Rendering and key encoding are local; the server owns the PTYs.

## Decisions

- **Three threads, the interface never on the socket.** The connection's thread connects, retries with backoff, and
  re-attaches the panes from their offsets after a loss. The client's reader parses each pane's bytes into its screen
  (termview's `screen_feed`) and swaps the model. A sender thread writes what the interface asks (keys, sizes, requests)
  from an outbox: the interface only appends to it.
- **One wake per burst.** The reader posts a wake to the interface once (`wake_owed`); the frame that runs takes it back.
  A flood of a hundred thousand blocks costs as many frames as the screen shows, never more.
- **Attached early.** The first model arrives on the reader before the window's first frame; the panes of the session's
  active tab are attached at once, at an estimated size, so that the first frame finds their screens filled.
- **Every tab of the session shown is attached**: a tab switch shows its panes at once. Other sessions are detached.
- **A pane's size is laid out once before it is told.** A box new in a frame has no layout: the grid keeps its size
  until its box was laid out, and a split new in a frame takes its room from its parent. A shell told a grid of two
  columns redraws for it (bash erases its lines), which a split once did.
- **The size is the server's.** The window says its grid; the server answers the pane's size (the smallest client's) in
  the stream's order; the view draws that size (`View.fixed`).
- **The window's keys never reach a pane**: a key of the actions' table is left to the interface; the others go to the
  pane with the keyboard, the pointer to the pane under it or holding a press.
- **Ctrl+K is the sessions' switcher** (the owner's choice; Ctrl+K is readline's kill-line in a shell, which Ctrl+U and
  Ctrl+W cover): the toolkit's palette opened on ardoise's sessions source; a name no session has makes one.

## Tests

`app_test.odin` (headless, a server of the test's own folder): a prompt drawn and a key's echo; a split whose new pane
takes the keyboard; a new tab and Ctrl+Tab. `shots_test.odin` (opt-in) draws the README's pictures.
