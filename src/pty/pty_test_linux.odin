#+build linux
package pty

// The terminal and its program, with no window: what a program writes arrives whole, a size given is the one the program
// reads, the end and its code come back, a read that waits is stopped by interrupt, the foreground program is named.
// Every wait has a bound: a watchdog interrupts a read that outlives it.

import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"

WATCHDOG :: 10 * time.Second

@(private = "file")
Watch :: struct { p: ^Pty, done: bool, fired: bool }

@(private = "file")
watch_start :: proc(w: ^Watch) -> ^thread.Thread {
	return thread.create_and_start_with_poly_data(w, proc(w: ^Watch) {
		began := time.tick_now()
		for !sync.atomic_load(&w.done) {
			if time.tick_since(began) > WATCHDOG { sync.atomic_store(&w.fired, true); interrupt(w.p); return }
			time.sleep(5 * time.Millisecond)
		}
	})
}

// Everything the program writes until it ends.
@(private = "file")
read_all :: proc(t: ^testing.T, p: ^Pty) -> string {
	w := Watch{p = p}
	th := watch_start(&w)
	out := make([dynamic]u8, context.temp_allocator)
	buf: [65536]u8
	for {
		n, ok := read(p, buf[:])
		if !ok { break }
		append(&out, ..buf[:n])
	}
	sync.atomic_store(&w.done, true)
	thread.join(th)
	thread.destroy(th)
	testing.expect(t, !w.fired, "the program did not end within the bound")
	return string(out[:])
}

@(test)
prints_and_ends_with_its_code :: proc(t: ^testing.T) {
	p, err := start({command = {"/bin/sh", "-c", "printf hello; exit 3"}})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	testing.expect(t, strings.contains(read_all(t, p), "hello"))
	testing.expect_value(t, wait(p).code, 3)
}

@(test)
the_size_given_is_the_one_read :: proc(t: ^testing.T) {
	p, err := start({command = {"/bin/sh", "-c", "read x; stty size"}, cols = 80, rows = 24})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	testing.expect(t, resize(p, 111, 33))
	testing.expect(t, write(p, transmute([]u8)string("go\n")))
	testing.expect(t, strings.contains(read_all(t, p), "33 111"))
	testing.expect_value(t, wait(p).code, 0)
}

@(test)
ten_megabytes_arrive_whole :: proc(t: ^testing.T) {
	SIZE :: 10 * 1024 * 1024
	p, err := start({command = {"/bin/sh", "-c", fmt.tprintf("head -c %d /dev/zero | tr '\\000' a", SIZE)}})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	got := read_all(t, p)
	testing.expect_value(t, strings.count(got, "a"), SIZE)
}

@(private = "file")
thread_sleeping :: proc(tid: int) -> bool {
	defer free_all(context.temp_allocator)
	data, err := os.read_entire_file(fmt.tprintf("/proc/self/task/%d/stat", tid), context.temp_allocator)
	if err != nil { return false }
	s := string(data)
	close := strings.last_index_byte(s, ')')
	return close >= 0 && close + 2 < len(s) && s[close + 2] == 'S'
}

@(test)
interrupt_stops_a_read :: proc(t: ^testing.T) {
	p, err := start({command = {"/bin/sh", "-c", "printf ready; exec sleep 30"}})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	// Wait until the shell has printed "ready" before interrupting the blocking read.
	w := Watch{p = p}
	wt := watch_start(&w)
	buf: [64]u8
	got := make([dynamic]u8, context.temp_allocator)
	for !strings.contains(string(got[:]), "ready") {
		n, ok := read(p, buf[:])
		if !ok { break }
		append(&got, ..buf[:n])
	}
	sync.atomic_store(&w.done, true)
	thread.join(wt)
	thread.destroy(wt)
	testing.expect(t, !w.fired && strings.contains(string(got[:]), "ready"), "the shell printed ready")

	Interrupter :: struct { p: ^Pty, tid: int, reading: bool }
	it := Interrupter{p = p, tid = sync.current_thread_id()}
	th := thread.create_and_start_with_poly_data(&it, proc(it: ^Interrupter) {
		began := time.tick_now()
		for time.tick_since(began) < WATCHDOG {
			if sync.atomic_load(&it.reading) && thread_sleeping(it.tid) { break }
			time.sleep(time.Millisecond)
		}
		interrupt(it.p)
	})
	defer { thread.join(th); thread.destroy(th) }
	began := time.tick_now()
	sync.atomic_store(&it.reading, true)
	_ = read_all(t, p)
	testing.expect(t, time.tick_since(began) < 5 * time.Second)
}

@(test)
the_foreground_program_is_named :: proc(t: ^testing.T) {
	p, err := start({command = {"/bin/sh", "-c", "exec sleep 5"}, dir = "/tmp"})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	// (exec replaces the shell: until then its name is sh; a bounded wait for the condition)
	named := false
	for i := 0; i < 400 && !named; i += 1 {
		if f, ok := foreground(p, context.temp_allocator); ok && f.name == "sleep" {
			named = true
			testing.expect_value(t, f.dir, "/tmp")
		} else {
			time.sleep(5 * time.Millisecond)
		}
	}
	testing.expect(t, named)
	hangup(p)
}

@(test)
the_environment_says_the_terminal :: proc(t: ^testing.T) {
	env := environment({"PATH=/usr/bin:/bin", "TERM=dumb"}, "ardoise", "1.2.3", {"EXTRA=1"}, context.temp_allocator)
	joined := strings.join(env, "\n", context.temp_allocator)
	testing.expect(t, strings.contains(joined, "TERM=xterm-256color"))
	testing.expect(t, !strings.contains(joined, "TERM=dumb"))
	testing.expect(t, strings.contains(joined, "TERM_PROGRAM=ardoise"))
	testing.expect(t, strings.contains(joined, "EXTRA=1"))
	testing.expect(t, strings.contains(joined, "PATH=/usr/bin:/bin"))
	// No empty entry in the inherited environment (Odin dev-2026-11a os.environ trailing "" bug on Linux).
	inherited := environment(nil, "ardoise", "1.2.3", nil, context.temp_allocator)
	for kv in inherited { testing.expect(t, len(kv) > 0, "inherited environment has an empty entry") }
}
