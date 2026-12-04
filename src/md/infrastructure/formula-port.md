# Pure-Formula Ardoise port

Ardoise now includes a standalone pure-Formula implementation in `src_fm/`, built by `build.fm` over `gui_toolkit`'s
`src_fm` (`gt:*`) with zero C, Rust, Zig, `libc`, or `libghostty-vt` dependencies.

## Layout

- `src_fm/vt.fm`: VT100/ANSI/xterm state machine (`Ground`, `Escape`, `Csi`, `Osc`), cell grid, 4,096-line circular
  scrollback ring, alternate screen buffer (`?1049h`/`?1049l`), 16/256/24-bit SGR colors, scroll regions (`DECSTBM`),
  OSC 0/2 window titles, and case-insensitive scrollback search.
- `src_fm/pty_linux.fm` and `src_fm/pty_windows.fm`: Linux `/dev/ptmx` pseudo-terminal using raw `formula:linux`
  syscalls (`TIOCSPTLCK`, `TIOCGPTN`, `TIOCSWINSZ`, `TIOCSCTTY`, `setsid`, `dup2`, `execve`) with a `gt:tasks` reader
  worker pushing bytes into a bounded 64 KiB spinlock ring.
- `src_fm/sessions.fm`: multi-host and multi-session registry (`Host_Machine`, `Term_Session`) with `gt:config` JSON
  persistence for remote computers and non-blocking ring draining.
- `src_fm/app.fm` and `src_fm/main.fm`: left computer/session tree (`gt:ui.tree_view`), workspace tabs
  (`gt:ui.pane_tabs`), optional split terminal panes (`gt:ui.dock_split`), coalesced `gt:render` terminal grid
  renderer, find-in-scrollback bar (`Ctrl+F`), Add Computer modal, Command Palette (`Ctrl+K`), Settings modal
  (`gt:prefs_page`, `gt:config`, `gt:shortcuts`), and auto-expiring toasts.
- `tests_fm/test_ardoise.fm`: headless debug and release test suite covering VT parsing, scrollback ring wrap and
  search, live Linux PTY echo and round-trip I/O, multi-host config persistence, synthetic UI interactions, and
  10,000-line ANSI throughput.

## Decisions

- **O(1) ring-indexed screen rows.** Full-screen scrolling advances `primary_top` modulo `rows` instead of copying
  `rows - 1` lines on each newline. Evicted rows copy only their trimmed non-blank prefix into the 4,096-line
  scrollback ring. On resize, a single in-place cyclic rotation linearizes the buffer before dimensions change.
- **Coalesced terminal draw spans.** The terminal pane clears once to the theme ground, merges adjacent cells that
  share a non-default background into one `Fill_Rect`, and merges adjacent characters that share a foreground color
  into one `Text_Run`. A 1280x720 colored terminal frame emits 196 draw commands.
- **Zero blocking calls on the UI thread.** Each live PTY runs its `poll` and `read` loop on a dedicated `gt:tasks`
  channel and writes raw bytes into a 64 KiB spinlock ring. The UI thread drains up to 64 KiB per session per frame.
  Closing a session sets `stop_flag` and calls `tasks.pool_cancel_and_wait` before closing descriptors or freeing
  memory.
- **Strict headless mode for tests and benchmarks.** Passing `--frames=N`, `--seed=N`, or `--bench` opens `gt:host`
  with `headless = true` so zero OS windows open.

## Refused alternatives

- **Linking `libghostty-vt` or `libc`.** A native Formula VT state machine eliminates the Zig build chain and produces
  one static x86-64 ELF binary.
- **Row-by-row memcopy on full-screen scroll.** Copying 31 rows per newline moved 545 MB during a 10,000-line feed and
  capped throughput near 30 MB/s. Ring-indexed rows raise throughput above 200 MB/s.
- **Static allocation of all 16 scrollback rings inside `Ardoise_App`.** Each active `Vt_Grid` allocates one virtual
  slab via `os.memory_allocate` (demand-paged by the OS) and releases it in `vt_destroy`.

## Measured

| Metric | Value (`--release`) |
|---|---|
| Static ELF64 binary size (`build/ardoise_fm`) | 619,832 bytes (~605 KiB) |
| Release compile time | ~0.68 s |
| VT parser throughput (10,000 colored ANSI lines) | 210.7 MB/s |
| Headless 1280x720 frame time (`--frames=100 --seed=2000`) | 598.0 us/frame (24.4 us layout+draw, 573.6 us raster) |
