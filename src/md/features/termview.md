# The terminal view (termview, trame:term's next version)

`src/termview` is the toolkit's `trame:term` (a grid of cells as a widget, rows as pictures keyed by their content:
[term-rows.md](../../../ext/trame/src/md/features/term-rows.md)) grown to what a terminal of today draws, and
`vt_screen.odin`, the standard source over `trame:vt`. It replaces trame:term when it moves; Tower then drops its own source
(`terminal.odin`, 1339 lines) for `vt_screen`.

## What it adds to trame:term

- **Styled underlines** (SGR 4:1 to 4:5): single, double, curly (a wave of one period per cell), dotted, dashed, each in
  its own colour (SGR 58); overline. Italic faces (`Style.font_italic`, `font_bold_italic`).
- **Wide graphemes**: a run of its own over two columns, centered on them whatever the fallback face's advance; the
  cursor on it is two cells wide.
- **Hyperlinks** (OSC 8): cells keep a link id; the link under the pointer is underlined over the rows, never recorded
  in them (a pointer that moves would record rows at each step). Ctrl and a click: `Outcome.Open_Link`.
- **Fine scroll**: the rows move by pixels (`View.fine`, within a row); a whole row moves the source's rows. The source
  gives one row above the grid (libghostty's overscan), which the fine scroll shows. At the top and at the bottom of the
  scrollback the fine scroll is none.
- **The cursor**: hollow when asked (`CURSOR_STYLE_BLOCK_HOLLOW`) and without the keyboard; it blinks when the program
  asks and the style allows, a frame woken at each half period and none otherwise; it is shown at once when it moves.
- **Synchronized output** (mode 2026): the source says `Picture.held`; the last picture stays, at most `HOLD_MOST_MS`.
- **Keys**: a key's text goes through the source's encoder with the key that typed it, so that the kitty keyboard
  protocol (every key as an escape code, releases) is the encoder's to say. Focus events (mode 1004). Double click: a
  word; triple click: a line (the emulation's own word and line rules).
- **Unique box per view**: each `View` builds its own UI box key (derived from `zoom_key` or its address) so switching
  between tabs never collides box scroll offsets, focus state, or damage spans across panes.
- **A fixed size** (`View.fixed`): a pane shared with a smaller client keeps its size; the grid is drawn at the top left,
  the rest is the background.
- `View.direct`: rows drawn without pictures, for a first frame drawn by the processor (the toolkit's cpu-first work).

## vt_screen: the threads

- The writing thread (the server's stream reader, a test) calls `screen_feed`: the lock is taken for each slice of 64 KiB
  of parse, never longer, and `changed` is set.
- The interface takes the screen in `picture`: `render_state_begin_update` under the lock, `end_update` after it; the
  rows are read from the render state, which is the interface's own, without the lock.
- Selection edits set `changed` under the lock so the interface can take a picture with no new terminal output.
  Libghostty marks the picture dirty so the view rebuilds rows that gain or lose selection. A selection query or the
  end of a drag does not request another picture.
- The effects of the program (vt.Effects) run on the writing thread, under the lock: the owner posts what they say.
  The render hold is the screen's own, passed on to the owner.

## Tests

The headless host prepares a picture before the first frame and between frames. Drawing reads that picture.
Scroll requests take effect at the next refresh, when the rows and scrollbar change together.
The host supplies a fixed cell advance so layout does not depend on font measurement during a build.

`termview_test.fm`: the styles reach the rows (bold, italic, curly and double underlines with their colour, a wide
grapheme); an echo builds one row, a frame at rest none; 100 MiB written in 1600 feeds cost one read of at most the
visible rows; the fine scroll in pixels and its ends; a hyperlink found under its cells; a word selected; the kitty
keyboard protocol; in a headless session, an echo records one row's picture and a frame at rest none.
Selection tests start from a clean picture. They check that the view rebuilds the affected rows when the selection
changes or disappears, with no more output or a resize.

## Images (kitty graphics)

- **The pixels cross once.** The source lists each frame's placements (cheap: positions and sizes); it reads an image's
  pixels only when the view has no texture for that image and generation. A texture unseen for two seconds is freed.
- **PNG through trame:png.** libghostty-vt ships no PNG decoder; trame:vt installs the toolkit's once per process, before a
  terminal is used by two threads (`sys_set` is not thread-safe). The server installs it too: its terminals store the
  images that snapshots carry.
- **Three layers**, as the protocol says: below the background, below the text, above the text; z orders a layer.
