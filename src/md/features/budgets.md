# Budgets: butter smooth, instant start

The owner's two first requirements. Each budget has a measure and a test that guards it. The reference machine: an RTX
4070 SUPER, a 2560×1440 screen at 180 Hz (a frame is 5.56 ms), a second 4K screen, Wayland. The CI runs the tests that
count (structural, always on); the tests that time are opt-in (`-define:...=true`, an optimised build), run by
`ardoisetool bench`.

## Budgets

| Requirement | Budget | Test |
|---|---|---|
| Cold start, no server: launch → window → shell → first glyphs | window ≤ 60 ms; first PTY bytes drawn ≤ 120 ms warm, ≤ 250 ms after a reboot; the shell's rc timed apart | `ARDOISE_START_TIMING` |
| New window, server running | prompt ≤ 50 ms | same, with a server |
| New tab or pane | prompt ≤ 1 frame after the key | the spare shell (structural) |
| Key → photon (echo, terminal at rest) | median ≤ 8 ms, p95 ≤ 12 ms at 180 Hz; never worse than foot | `ARDOISE_LATENCY` |
| Scroll at 180 Hz, a 4K grid (≈ 400×100 cells) | 0 frame lost of 2000; interface thread ≤ 2 ms per frame (p99) | `ARDOISE_SCROLL_TIMING` |
| Throughput: `cat` of 1 GiB | ≥ 90 % of what a reader that only drains the PTY gets on the same machine; no interface frame over 5.56 ms during the flood; Ctrl+C visible in ≤ 2 frames | `ARDOISE_FLOOD_TIMING` |
| Resize (drag the edge, 100 000 lines of history) | each frame ≤ 5.56 ms; never an empty area or stretched content | `ARDOISE_RESIZE_TIMING` |
| Fine scroll (touchpad) | an offset in pixels, not lines | structural |

The throughput budget is relative on purpose: the terminal must never be the bottleneck. The best terminals drain a
Linux PTY at 1 GiB/s and more; a fixed figure would hide where the limit is.

## Always on (counters, not times)

- **No blocking call on the interface thread**: the PTY, the socket and files go through `base.blocking`, which fails
  on that thread.
- **Coalescing**: a flood of 100 MiB updates the render state at most once per simulated frame.
- **Least damage**: an echoed key records one row; a frame at rest records none.
- **Parallel start**: the trace of `--trace-start` shows the server asked before the first frame.

`First_Frame` marks the first picture submitted by the main window. `First_Glyphs` marks the first submitted picture
with terminal glyphs in any window. A build can finish while Metal still waits for a drawable. Pair the terminal
draw callback with the same window's `Host.picture_submitted` in `after_frame`. Trame reports an accepted
presentation for a native window and a final GPU submission for an offscreen target.

Consume the glyph draw even when submission fails. A later blank picture cannot confirm it. If the native event loop
runs a nested frame before `after_frame`, give it its own glyph draw. Restore the outer draw when the nested frame ends.

The interface submits the report to a worker after both picture marks exist. At close, the shutdown worker drains
accepted work and writes the report if no worker wrote it. If startup ended early, the report lists the marks reached.
The report keeps the same names, order and units.

## Measured

Filled by `ardoisetool bench` on the reference machine; each row says the build and the date of its run.

To measure at rest. The first runs (November 2026) ran while other builds held the machine (load average 30 to 130,
the bench at `nice 19`): the same step took from 80 ms to 3 s from one run to the next, so no figure of them is kept.
The benches run (`ardoisetool bench start|drain|latency|flood|scroll|resize|all`), each bounded: a stuck phase fails
in a minute and says which.

| Budget | Measured | Build, date |
|---|---|---|
| Start, server running | to measure at rest | |
| Start, with the server's start | to measure at rest | |
| Raw PTY drain (the reference) | to measure at rest | |
| Throughput through ardoise | to measure at rest | |
| Key → drawn frame | to measure at rest | |
| Scroll, 4K grid | to measure at rest | |
| Resize, 100 000 lines | to measure at rest | |

What the bench of the start splits: the server answers first (its greeting), then the window opens, then the shell's
first bytes arrive. The headless window opens on the software renderer, slower to start than a GPU's device: the start
budget is the real program's (`--trace-start`), which the bench of the start does not replace.
