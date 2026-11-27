package ardoise

// --trace-start: the start's steps, each with its time since the process began, on the standard error once the first
// glyphs of a shell are drawn. The order is the budget's structural test: the server is asked before the window opens
// (src/md/features/budgets.md). Marks are atomic stores: any thread marks its step.

import "core:fmt"
import "core:os"
import "core:sync"
import "core:time"

Trace_Step :: enum u8 {
	Process,        // main began
	Server_Asked,   // the connection's thread started
	Server_Up,      // the server answered its greeting (started by us or found)
	Window,         // the window is open
	First_Frame,    // the window's first frame is out
	First_Bytes,    // a pane's first bytes reached its screen
	First_Glyphs,   // a frame drew a pane with glyphs
}

trace_on: bool
@(private = "file") trace_ticks: [Trace_Step]i64   // (atomic) nanoseconds of time.tick_now, 0: not yet
@(private = "file") trace_said: bool

trace_mark :: proc "contextless" (step: Trace_Step) {
	now := time.tick_now()._nsec
	sync.atomic_compare_exchange_strong(&trace_ticks[step], 0, now)
}

// (a bench that starts the window ten times in one process: each start's trace from zero)
trace_reset :: proc "contextless" () {
	for step in Trace_Step { sync.atomic_store(&trace_ticks[step], 0) }
}

trace_at :: proc(step: Trace_Step) -> (ms: f64, ok: bool) {
	t := sync.atomic_load(&trace_ticks[step])
	start := sync.atomic_load(&trace_ticks[.Process])
	if t == 0 || start == 0 { return }
	return f64(t - start) / 1e6, true
}

// (the interface's thread, once: the trace to the standard error, after the first glyphs)
trace_report :: proc() {
	if !trace_on || trace_said { return }
	if _, done := trace_at(.First_Glyphs); !done { return }
	trace_said = true
	for step in Trace_Step {
		if ms, ok := trace_at(step); ok { fmt.eprintfln("ardoise start: %-13v %8.2f ms", step, ms) }
	}
	_ = os.flush(os.stderr)
}
