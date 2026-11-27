package ardoise

// The budgets of src/md/features/budgets.md, measured on the real program, headless (the software renderer): opt-in,
// each with its define, run by `ardoisetool bench` with an optimised build. Each waits for a condition with a bound;
// none waits for a fixed delay. The figures they print go in the intent file. The samples live on the heap: a frame
// frees the temporary allocator.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import host "gt:host"
import session "gt:testkit/session"
import pty "pty"
import termview "termview"

START_TIMING   :: #config(ARDOISE_START_TIMING, false)
LATENCY_TIMING :: #config(ARDOISE_LATENCY, false)
FLOOD_TIMING   :: #config(ARDOISE_FLOOD_TIMING, false)
SCROLL_TIMING  :: #config(ARDOISE_SCROLL_TIMING, false)
RESIZE_TIMING  :: #config(ARDOISE_RESIZE_TIMING, false)
FLOOD_BYTES    :: #config(ARDOISE_FLOOD_BYTES, 1 << 30)

// A command line typed, then Enter (a "\r" typed is a character, not the key).
@(private = "file")
run_line :: proc(s: ^session.Session, line: string) {
	session.type_text(s, line)
	session.key(s, .Return)
}

@(private = "file")
percentile :: proc(xs: []f64, p: f64) -> f64 {
	if len(xs) == 0 { return 0 }
	s := slice.clone(xs, runtime.heap_allocator())
	defer delete(s, runtime.heap_allocator())
	slice.sort(s)
	return s[min(int(p * f64(len(s) - 1) + 0.5), len(s) - 1)]
}

// The start, in the process (the server a thread of the test; the window headless, the software renderer): from the
// connection's start to the first frame that draws the prompt. Twice: a server that runs already (a new window), and
// a server that starts at the same moment as the window (the cold start, the shell's rc included). Ten runs each.
@(test)
start_timing :: proc(t: ^testing.T) {
	when !START_TIMING { return }
	for cold in ([?]bool{false, true}) {
		window, prompt := make([dynamic]f64, runtime.heap_allocator()), make([dynamic]f64, runtime.heap_allocator())
		for _ in 0 ..< 10 {
			w, p := start_once(t, cold)
			append(&window, w)
			append(&prompt, p)
		}
		fmt.printfln("START %s: window open %.1f ms (median), prompt drawn %.1f ms (median), %.1f ms (max)", cold ? "with the server's start" : "server running", percentile(window[:], 0.5), percentile(prompt[:], 0.5), percentile(prompt[:], 1))
	}
}

@(private = "file")
start_once :: proc(t: ^testing.T, cold: bool) -> (window_ms, prompt_ms: f64) {
	context.allocator = runtime.heap_allocator()
	ts: ^Test_Server
	if !cold { ts = test_server(t) }
	trace_reset()
	trace_mark(.Process)
	began := time.tick_now()
	if cold {
		// (the server's thread starts and the window opens at once: the connection retries until it answers)
		ts = test_server_async(t)
	}
	conn := conn_start("")
	app := app_open({conn = conn, headless = true, size = {1000, 640}, pref_args = test_prefs(nil)})
	window_ms = time.duration_milliseconds(time.tick_since(began))
	trace_mark(.Window)
	// (frames as the window's loop makes them, without a test session: ten starts in one test)
	host.host_frame(&app.main)
	for k := 0; k < 100000 && !prompt_shown(nil, app); k += 1 { host.host_frame(&app.main) }
	host.host_frame(&app.main)
	prompt_ms = time.duration_milliseconds(time.tick_since(began))
	steps := make([dynamic]string, runtime.heap_allocator())
	defer delete(steps)
	for step in Trace_Step {
		if ms, ok := trace_at(step); ok { append(&steps, fmt.aprintf("%v %.0f", step, ms, allocator = runtime.heap_allocator())) }
	}
	fmt.printfln("START step (%s): %s", cold ? "cold" : "warm", strings.join(steps[:], ", ", context.temp_allocator))
	for s in steps { delete(s, runtime.heap_allocator()) }
	app_close(app)
	test_server_stop(ts)
	return
}

// Key to photon, as far as the program goes: a key injected, the frame that draws its echo. The echo comes from a
// program in raw mode (cat after stty raw -echo), through the server, into the window's screen.
@(test)
latency :: proc(t: ^testing.T) {
	when !LATENCY_TIMING { return }
	s, app := start(t, {1280, 760})
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	run_line(s, "stty raw -echo; printf REA''DY; cat")
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "READY") }, "cat in raw mode")
	pv := focused_pane(app)
	ms := make([dynamic]f64, runtime.heap_allocator())
	letters := "abcdefghijklmnopqrstuvwxyz"
	for i in 0 ..< 500 {
		before := sync.atomic_load(&pv.offset)
		ch := letters[i % len(letters):][:1]
		began := time.tick_now()
		session.type_text(s, ch)
		// (frames until the echo is drawn: its bytes in the screen, then the frame that took them)
		for k := 0; k < 10000; k += 1 {
			if sync.atomic_load(&pv.offset) > before && !termview.screen_changed(&pv.screen) { break }
			session.frame(s)
		}
		session.frame(s)
		append(&ms, time.duration_milliseconds(time.tick_since(began)))
	}
	fmt.printfln("LATENCY key to drawn frame: median %.2f ms, p95 %.2f ms, max %.2f ms (500 keys)", percentile(ms[:], 0.5), percentile(ms[:], 0.95), percentile(ms[:], 1))
}

// A flood through the whole chain (the PTY, the server's parse, the socket, the window's parse) against what a reader
// that only drains a PTY gets; the interface's frames during it; Ctrl+C under a flood.
@(test)
flood :: proc(t: ^testing.T) {
	when !FLOOD_TIMING { return }
	// (each phase has its bound, and the test its own: a stuck flood fails in a minute, its last phase said)
	testing.set_fail_timeout(t, 3 * time.Minute)
	// the raw drain, the reference
	fmt.eprintln("FLOOD the raw drain…")
	raw := raw_drain(FLOOD_BYTES)
	s, app := start(t, {1280, 760})
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	fmt.eprintfln("FLOOD the raw drain: %.0f MiB/s; the window's shell is up", raw)
	pv := focused_pane(app)
	command := fmt.tprintf("yes aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa | head -c %d; echo FLOOD''END", FLOOD_BYTES)
	start_offset := sync.atomic_load(&pv.offset)
	run_line(s, command)
	frames := make([dynamic]f64, runtime.heap_allocator())
	began := time.tick_now()
	last_said := began
	for time.tick_since(began) < 60 * time.Second {
		f0 := time.tick_now()
		session.frame(s)
		append(&frames, time.duration_milliseconds(time.tick_since(f0)))
		if pane_says(s, app, "FLOODEND") { break }
		if time.tick_since(last_said) > time.Second {
			last_said = time.tick_now()
			fmt.eprintfln("FLOOD %d frames, %d MiB", len(frames), (sync.atomic_load(&pv.offset) - start_offset) >> 20)
		}
	}
	if !pane_says(s, app, "FLOODEND") { fmt.eprintln("FLOOD the flood did not end in 60 s") }
	seconds := time.duration_seconds(time.tick_since(began))
	got := f64(sync.atomic_load(&pv.offset) - start_offset)
	rate := got / seconds / (1 << 20)
	over := 0
	for f in frames { if f > 5.56 { over += 1 } }
	fmt.printfln("FLOOD %.0f MiB in %.2f s: %.0f MiB/s through ardoise; the raw drain %.0f MiB/s: %.0f %%", got / (1 << 20), seconds, rate, raw, 100 * rate / raw)
	fmt.printfln("FLOOD frames: %d, median %.2f ms, p99 %.2f ms, max %.2f ms, over 5.56 ms: %d", len(frames), percentile(frames[:], 0.5), percentile(frames[:], 0.99), percentile(frames[:], 1), over)
	// Ctrl+C under a flood: the time until the screen shows the prompt again
	// (a flood that does not end: its bytes flow for half a second first)
	run_line(s, "yes")
	o0 := sync.atomic_load(&pv.offset)
	y0 := time.tick_now()
	for time.tick_since(y0) < 30 * time.Second && sync.atomic_load(&pv.offset) < o0 + (1 << 20) { session.frame(s) }
	c0 := time.tick_now()
	session.key(s, .C, {.Ctrl})
	frames_to := 1
	stopped := false
	for ; time.tick_since(c0) < 20 * time.Second; frames_to += 1 {
		session.frame(s)
		text := termview.screen_text(&pv.screen, context.temp_allocator)
		if strings.has_suffix(strings.trim_space(text), "$") { stopped = true; break }
	}
	fmt.printfln("FLOOD Ctrl+C: %.1f ms, %d frames, until the prompt shows (%s)", time.duration_milliseconds(time.tick_since(c0)), frames_to, stopped ? "shown" : "NOT SHOWN in 20 s")
}

// What a PTY gives a reader that does nothing but read, for the same flood.
@(private = "file")
raw_drain :: proc(bytes: int) -> f64 {
	p, err := pty.start({command = {"/bin/sh", "-c", fmt.tprintf("yes aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa | head -c %d", bytes)}, cols = 200, rows = 60})
	if err != .None { return 1 }
	defer pty.destroy(p)
	buf := make([]u8, 1 << 16, context.temp_allocator)
	total := 0
	began := time.tick_now()
	for time.tick_since(began) < 60 * time.Second {
		n, ok := pty.read(p, buf)
		if !ok { break }
		total += n
	}
	pty.hangup(p)
	_ = pty.wait(p)
	return f64(total) / time.duration_seconds(time.tick_since(began)) / (1 << 20)
}

// The fine scroll of a 4K grid (about 400 × 100 cells) full of text, a pixel a frame over 2000 frames: the frame's time.
@(test)
scroll :: proc(t: ^testing.T) {
	when !SCROLL_TIMING { return }
	s, app := start(t, {3840, 2160}, {"--pref", "terminal.font_size=12"})
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	pv := focused_pane(app)
	run_line(s, "for i in $(seq 1 3000); do printf '\\033[3%dm%05d \\033[0mThe quick brown fox jumps over the lazy dog, %s\\n' $((i % 7 + 1)) $i 'lorem ipsum dolor sit amet consectetur adipiscing elit sed do eiusmod tempor incididunt ut labore et dolore magna aliqua ut enim ad minim veniam quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat'; done; echo SCROLL''END")
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "SCROLLEND") }, "the text", bound = 120 * time.Second)
	session.frames(s, 5)
	ms := make([dynamic]f64, runtime.heap_allocator())
	for i in 0 ..< 2000 {
		termview.scroll_pixels(&pv.view, i < 1000 ? -1 : 1)
		f0 := time.tick_now()
		session.frame(s)
		append(&ms, time.duration_milliseconds(time.tick_since(f0)))
	}
	over := 0
	for f in ms { if f > 5.56 { over += 1 } }
	fmt.printfln("SCROLL grid %dx%d: frame median %.2f ms, p99 %.2f ms, max %.2f ms, over 5.56 ms: %d of 2000", pv.view.cols, pv.view.rows, percentile(ms[:], 0.5), percentile(ms[:], 0.99), percentile(ms[:], 1), over)
}

// 200 steps of a window's resize with 100 000 lines of history: each frame's time.
@(test)
resize :: proc(t: ^testing.T) {
	when !RESIZE_TIMING { return }
	s, app := start(t, {1600, 1000}, {"--pref", "terminal.scrollback=100000"})
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	run_line(s, "seq 1 100000; echo RESIZE''END")
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "RESIZEEND") }, "the history", bound = 120 * time.Second)
	ms := make([dynamic]f64, runtime.heap_allocator())
	for i in 0 ..< 200 {
		w := 1600 - (i % 100) * 6
		session.resize(s, {w, 1000})
		f0 := time.tick_now()
		session.frame(s)
		append(&ms, time.duration_milliseconds(time.tick_since(f0)))
	}
	over := 0
	for f in ms { if f > 5.56 { over += 1 } }
	fmt.printfln("RESIZE 200 steps, 100 000 lines: frame median %.2f ms, p99 %.2f ms, max %.2f ms, over 5.56 ms: %d", percentile(ms[:], 0.5), percentile(ms[:], 0.99), percentile(ms[:], 1), over)
}

_ :: os
