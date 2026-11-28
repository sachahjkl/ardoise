#+build linux
package shellserver

// A real server in the test's own folder, its panes real shells: a session made, a pane's echo streamed, two clients'
// sizes (the smallest wins), a client that comes back gets a snapshot or its missing bytes, run --wait answers at the
// end, the state file brings the layout back. Every wait has a bound.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"
import vt "../vt"

BOUND :: 10 * time.Second

// (package-level: the server's options keep slices of them for its whole life)
@(private = "file", rodata) TEST_SHELL := [?]string{"/bin/sh"}
@(private = "file", rodata) TEST_ENV := [?]string{"PS1=$ ", "ENV="}

@(private = "file")
Seen :: struct {
	lock:      sync.Mutex,
	output:    [dynamic]u8,
	snapshots: int,
	snapshot:  []u8,
	sizes:     [dynamic]Size,
	events:    [dynamic]string,
	offset:    u64,
}

@(private = "file")
hooks_of :: proc(seen: ^Seen) -> Client_Hooks {
	return {
		user = seen,
		output = proc(user: rawptr, pane: u32, offset: u64, data: []u8) {
			s := (^Seen)(user)
			sync.lock(&s.lock); defer sync.unlock(&s.lock)
			append(&s.output, ..data)
			s.offset = offset + u64(len(data))
		},
		snapshot = proc(user: rawptr, pane: u32, offset: u64, cols, rows: u16, native: bool, data: []u8) {
			s := (^Seen)(user)
			sync.lock(&s.lock); defer sync.unlock(&s.lock)
			s.snapshots += 1
			delete(s.snapshot)
			s.snapshot = make([]u8, len(data))
			copy(s.snapshot, data)
			s.offset = offset
		},
		size = proc(user: rawptr, pane: u32, size: Size) {
			s := (^Seen)(user)
			sync.lock(&s.lock); defer sync.unlock(&s.lock)
			append(&s.sizes, size)
		},
		event = proc(user: rawptr, event: string) {
			s := (^Seen)(user)
			sync.lock(&s.lock); defer sync.unlock(&s.lock)
			append(&s.events, strings.clone(event))
		},
	}
}

@(private = "file")
seen_free :: proc(s: ^Seen) {
	// (the hooks run on the client's reader, whose allocator is the heap)
	context.allocator = runtime.heap_allocator()
	delete(s.output); delete(s.snapshot); delete(s.sizes)
	for e in s.events { delete(e) }
	delete(s.events)
}

@(private = "file")
Running :: struct { opts: Server_Options, th: ^thread.Thread }

@(private = "file")
server_up :: proc(t: ^testing.T, name: string, state := false, restore := false) -> ^Running {
	dir := fmt.aprintf("%s/ardoise-test-%s-%d", os.get_env("TMPDIR", context.temp_allocator) != "" ? os.get_env("TMPDIR", context.temp_allocator) : "/tmp", name, os.get_pid())
	_ = os.make_directory_all(dir)
	r := new(Running)
	r.opts = {dir = dir, program = "ardoise", version = "0.0.0-test", vt_commit = "test", shell = TEST_SHELL[:], env = TEST_ENV[:], state_dir = state ? dir : "", restore = restore}
	r.th = thread.create_and_start_with_poly_data(r, proc(r: ^Running) { serve(r.opts) })
	// (a bounded wait for its socket)
	began := time.tick_now()
	for time.tick_since(began) < BOUND {
		if l, ok := connect(dir); ok { link_destroy(l); break }
		time.sleep(2 * time.Millisecond)
	}
	return r
}

@(private = "file")
server_down :: proc(r: ^Running) {
	if c, why := client_connect(r.opts.dir, {client = "test"}, {}); why == "" {
		client_call(c, "server.stop")
		thread.join(r.th)
		client_destroy(c)
	} else {
		thread.join(r.th)
	}
	thread.destroy(r.th)
	delete(r.opts.dir)
	free(r)
}

@(private = "file")
wait_for :: proc(t: ^testing.T, s: ^Seen, what: string, test: proc(s: ^Seen, what: string) -> bool) -> bool {
	began := time.tick_now()
	for time.tick_since(began) < BOUND {
		sync.lock(&s.lock)
		ok := test(s, what)
		sync.unlock(&s.lock)
		if ok { return true }
		time.sleep(2 * time.Millisecond)
	}
	testing.expectf(t, false, "waited for %s", what)
	return false
}

@(private = "file")
output_has :: proc(s: ^Seen, what: string) -> bool { return strings.contains(string(s.output[:]), what) }

@(private = "file")
call :: proc(t: ^testing.T, c: ^Client, method, params: string) -> json.Value {
	result, why := client_call_wait(c, method, params, BOUND, context.temp_allocator)
	testing.expectf(t, why == "", "%s: %s", method, why)
	v, _ := json.parse_string(result, parse_integers = true, allocator = context.temp_allocator)
	return v
}

@(test)
a_session_streams_its_pane :: proc(t: ^testing.T) {
	r := server_up(t, "stream")
	defer server_down(r)
	seen: Seen
	defer seen_free(&seen)
	c, why := client_connect(r.opts.dir, {client = "test", vt = "test"}, hooks_of(&seen))
	testing.expect_value(t, why, "")
	if c == nil { return }
	defer client_destroy(c)
	ids := call(t, c, "session.new", `{"cols":80,"rows":24}`)
	pane := field_int(ids, "pane")
	testing.expect(t, pane > 0)
	call(t, c, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":80,"rows":24}}`, pane))
	wait_for(t, &seen, "a snapshot", proc(s: ^Seen, _: string) -> bool { return s.snapshots == 1 })
	client_input(c, u32(pane), transmute([]u8)string("echo hel''lo\r"))
	wait_for(t, &seen, "hello", output_has)
	// the server's own view of it
	text := call(t, c, "pane.capture", fmt.tprintf(`{{"pane":%d}}`, pane))
	testing.expect(t, strings.contains(field_text(text, "text"), "hello"))
	list := call(t, c, "session.list", "{}")
	sessions, _ := field(list, "sessions").(json.Array)
	testing.expect_value(t, len(sessions), 1)
}

// Two clients on one pane: the pane takes the smallest size; the smaller gone, it grows again to the other's.
@(test)
the_smallest_client_sizes_the_pane :: proc(t: ^testing.T) {
	r := server_up(t, "size")
	defer server_down(r)
	a, b: Seen
	defer { seen_free(&a); seen_free(&b) }
	ca, _ := client_connect(r.opts.dir, {client = "a", vt = "test"}, hooks_of(&a))
	cb, _ := client_connect(r.opts.dir, {client = "b", vt = "test"}, hooks_of(&b))
	if ca == nil || cb == nil { return }
	defer client_destroy(ca)
	ids := call(t, ca, "session.new", `{"cols":100,"rows":30}`)
	pane := field_int(ids, "pane")
	call(t, ca, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":100,"rows":30}}`, pane))
	call(t, cb, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":70,"rows":40}}`, pane))
	wait_for(t, &a, "70 by 30", proc(s: ^Seen, _: string) -> bool { return len(s.sizes) > 0 && s.sizes[len(s.sizes) - 1].cols == 70 && s.sizes[len(s.sizes) - 1].rows == 30 })
	client_input(ca, u32(pane), transmute([]u8)string("stty size\r"))
	wait_for(t, &a, "30 70", output_has)
	client_destroy(cb)
	wait_for(t, &a, "100 by 30", proc(s: ^Seen, _: string) -> bool { return len(s.sizes) > 0 && s.sizes[len(s.sizes) - 1].cols == 100 })
}

// A client that comes back: from its offset when the ring still has the bytes; else a snapshot that libghostty-vt
// decodes into the same screen.
@(test)
a_client_that_comes_back :: proc(t: ^testing.T) {
	r := server_up(t, "back")
	defer server_down(r)
	first: Seen
	defer seen_free(&first)
	c, _ := client_connect(r.opts.dir, {client = "test", vt = "test"}, hooks_of(&first))
	if c == nil { return }
	ids := call(t, c, "session.new", `{"cols":80,"rows":24}`)
	pane := field_int(ids, "pane")
	call(t, c, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":80,"rows":24}}`, pane))
	client_input(c, u32(pane), transmute([]u8)string("echo one''two\r"))
	wait_for(t, &first, "onetwo", output_has)
	sync.lock(&first.lock)
	stopped := first.offset
	sync.unlock(&first.lock)
	client_destroy(c)
	// back from where it stopped: the bytes since, no snapshot
	again: Seen
	defer seen_free(&again)
	c2, _ := client_connect(r.opts.dir, {client = "test", vt = "test"}, hooks_of(&again))
	if c2 == nil { return }
	defer client_destroy(c2)
	call(t, c2, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":80,"rows":24,"from":%d}}`, pane, stopped))
	client_input(c2, u32(pane), transmute([]u8)string("echo thr''ee\r"))
	wait_for(t, &again, "three", output_has)
	testing.expect_value(t, again.snapshots, 0)
	// a third, from nothing: a snapshot, decoded into a terminal that shows both lines
	third: Seen
	defer seen_free(&third)
	c3, _ := client_connect(r.opts.dir, {client = "test", vt = "test"}, hooks_of(&third))
	if c3 == nil { return }
	defer client_destroy(c3)
	call(t, c3, "pane.attach", fmt.tprintf(`{{"pane":%d}}`, pane))
	if !wait_for(t, &third, "a snapshot", proc(s: ^Seen, _: string) -> bool { return s.snapshots == 1 }) { return }
	dec: vt.Snapshot_Decoder
	testing.expect_value(t, vt.snapshot_decoder_new_buf(nil, &dec, raw_data(third.snapshot), uint(len(third.snapshot))), vt.Result(vt.SUCCESS))
	defer vt.snapshot_decoder_free(dec)
	term: vt.Terminal
	testing.expect_value(t, vt.snapshot_decoder_decode(dec, &term), vt.Result(vt.SUCCESS))
	defer vt.terminal_free(term)
	f: vt.Formatter
	vt.formatter_terminal_new(nil, &f, term)
	defer vt.formatter_free(f)
	out := make([dynamic]u8, context.temp_allocator)
	vt.formatter_format(f, vt.writer_of(&out))
	testing.expect(t, strings.contains(string(out[:]), "onetwo") && strings.contains(string(out[:]), "three"))
}

@(test)
run_wait_answers_at_the_end :: proc(t: ^testing.T) {
	r := server_up(t, "run")
	defer server_down(r)
	c, _ := client_connect(r.opts.dir, {client = "test"}, {})
	if c == nil { return }
	defer client_destroy(c)
	v := call(t, c, "pane.run", `{"command":["/bin/sh","-c","echo out; exit 7"],"wait":true,"capture":true}`)
	testing.expect_value(t, field_int(v, "exit_code"), 7)
	testing.expect(t, strings.contains(field_text(v, "output"), "out"))
}

// The state file: a session of two panes split, the server ended and started again on the same folder.
@(test)
the_layout_comes_back :: proc(t: ^testing.T) {
	r := server_up(t, "state", state = true)
	c, _ := client_connect(r.opts.dir, {client = "test"}, {})
	if c == nil { server_down(r); return }
	ids := call(t, c, "session.new", `{"name":"work","dir":"/tmp"}`)
	call(t, c, "pane.split", fmt.tprintf(`{{"pane":%d,"axis":"down","ratio":0.3}}`, field_int(ids, "pane")))
	client_call_wait(c, "server.stop", "{}", BOUND, context.temp_allocator)
	client_destroy(c)
	thread.join(r.th)
	thread.destroy(r.th)
	r.opts.restore = true
	r.th = thread.create_and_start_with_poly_data(r, proc(r: ^Running) { serve(r.opts) })
	began := time.tick_now()
	c2: ^Client
	for c2 == nil && time.tick_since(began) < BOUND {
		c2, _ = client_connect(r.opts.dir, {client = "test"}, {})
		if c2 == nil { time.sleep(2 * time.Millisecond) }
	}
	if c2 == nil { testing.expect(t, false, "the server came back"); return }
	list := call(t, c2, "session.list", "{}")
	client_destroy(c2)
	server_down(r)
	sessions, _ := field(list, "sessions").(json.Array)
	if !testing.expect_value(t, len(sessions), 1) { return }
	testing.expect_value(t, field_text(sessions[0], "name"), "work")
	tabs, _ := field(sessions[0], "tabs").(json.Array)
	layout := field(tabs[0], "layout")
	testing.expect_value(t, field_text(layout, "split"), "down")
	ratio, _ := field(layout, "ratio").(json.Float)
	testing.expect(t, abs(ratio - 0.3) < 0.001)
}

// OSC 7577: a report with the right mac and time is recorded; a wrong mac or an old time is ignored; clear clears.
@(test)
resume_reports :: proc(t: ^testing.T) {
	token := "abcdefghijklmnopqrstuvwxyz012345"
	now := time.now()
	unix := time.time_to_unix(now)
	report :: proc(body, token: string) -> string {
		return fmt.tprintf("%s:mac=%s", body, mac_of(body, token))
	}
	body := fmt.tprintf("pid=42:time=%d:argv=bnZpbQ==,LVM=:cwd=L3RtcA==", unix)
	r, outcome := resume_parse(report(body, token), token, now, 0, 0)
	testing.expect_value(t, outcome, Resume_Outcome.Recorded)
	testing.expect(t, len(r.argv) == 2 && r.argv[0] == "nvim" && r.argv[1] == "-S")
	testing.expect_value(t, r.cwd, "/tmp")
	resume_free(&r)
	_, wrong := resume_parse(report(body, "another-token-of-enough-length"), token, now, 0, 0)
	testing.expect_value(t, wrong, Resume_Outcome.Ignored)
	old := fmt.tprintf("pid=42:time=%d:argv=bnZpbQ==", unix - 600)
	_, late := resume_parse(report(old, token), token, now, 0, 0)
	testing.expect_value(t, late, Resume_Outcome.Ignored)
	clear_ := fmt.tprintf("pid=42:time=%d:clear=1", unix)
	_, cleared := resume_parse(report(clear_, token), token, now, 0, 0)
	testing.expect_value(t, cleared, Resume_Outcome.Cleared)
	bad := fmt.tprintf("pid=42:time=%d:argv=LXg=", unix)   // ("-x": a first element cannot start with a dash)
	_, rejected := resume_parse(report(bad, token), token, now, 0, 0)
	testing.expect_value(t, rejected, Resume_Outcome.Rejected)
	testing.expect_value(t, resume_command_line({"nvim", "it's"}, context.temp_allocator), "'nvim' 'it'\\''s'")
}

// Tower's sessions: a group per program, listed alone by its group or its folder, kept by the state file.
@(test)
sessions_of_a_group :: proc(t: ^testing.T) {
	r := server_up(t, "group", state = true)
	c, why := client_connect(r.opts.dir, {client = "test"}, {})
	if !testing.expect(t, why == "", why) { server_down(r); return }
	call(t, c, "session.new", `{"name":"mine"}`)
	call(t, c, "session.new", `{"name":"project","dir":"/tmp","group":"tower"}`)
	count :: proc(v: json.Value) -> int { a, _ := v.(json.Object)["sessions"].(json.Array); return len(a) }
	testing.expect_value(t, count(call(t, c, "session.list", `{}`)), 2)
	testing.expect_value(t, count(call(t, c, "session.list", `{"group":"tower"}`)), 1)
	testing.expect_value(t, count(call(t, c, "session.list", `{"group":"tower","dir":"/tmp"}`)), 1)
	testing.expect_value(t, count(call(t, c, "session.list", `{"group":"tower","dir":"/home"}`)), 0)
	client_destroy(c)
	server_down(r)
	// (the server again, on its state file: the group is still the session's)
	r2 := server_up(t, "group", state = true, restore = true)
	defer server_down(r2)
	c2, why2 := client_connect(r2.opts.dir, {client = "test"}, {})
	if !testing.expect(t, why2 == "", why2) { return }
	defer client_destroy(c2)
	v := call(t, c2, "session.list", `{"group":"tower"}`)
	a, _ := v.(json.Object)["sessions"].(json.Array)
	if testing.expect_value(t, len(a), 1) {
		name, _ := a[0].(json.Object)["name"].(json.String)
		testing.expect_value(t, name, "project")
	}
}

@(test)
ssh_targets :: proc(t: ^testing.T) {
	Case :: struct { in_, host, port: string, ok: bool }
	cases := [?]Case{
		{"ssh://me@box", "me@box", "", true},
		{"ssh://me@box:2222/", "me@box", "2222", true},
		{"me@box", "me@box", "", true},
		{"ssh://[::1]", "::1", "", true},
		{"ssh://me@[::1]:22", "me@::1", "22", true},
		{"ssh://me@box:", "", "", false},
		{"ssh://", "", "", false},
		{"ssh://-oProxyCommand=x", "", "", false},
		{"ssh://me@box:22x", "", "", false},
		{"ssh://me@box /bin", "", "", false},
	}
	for c in cases {
		host, port, ok := ssh_target(c.in_)
		testing.expectf(t, ok == c.ok && (!ok || host == c.host && port == c.port), "%s: %s %s %v", c.in_, host, port, ok)
	}
}

// The protocols a program speaks, through a real shell: what the server records (OSC 7501, 9;4, 133), what it tells
// the clients (OSC 9, 777, 52), and what it answers (DECRQM of modes 2026 and 2027, the kitty keyboard and graphics
// queries, mode 2048's size report, mode 2031's report on a theme change). An answer reaches the shell's terminal,
// whose echo shows it in the output: that is what the test reads.
@(test)
the_protocols :: proc(t: ^testing.T) {
	r := server_up(t, "protocols")
	defer server_down(r)
	seen: Seen
	defer seen_free(&seen)
	c, why := client_connect(r.opts.dir, {client = "test", vt = "test"}, hooks_of(&seen))
	if !testing.expect(t, why == "", why) { return }
	defer client_destroy(c)
	ids := call(t, c, "session.new", `{"cols":80,"rows":24}`)
	pane := u32(field_int(ids, "pane"))
	call(t, c, "events.subscribe", "{}")
	call(t, c, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":80,"rows":24}}`, pane))
	wait_for(t, &seen, "a snapshot", proc(s: ^Seen, _: string) -> bool { return s.snapshots == 1 })
	run :: proc(c: ^Client, pane: u32, line: string) { client_input(c, pane, transmute([]u8)strings.concatenate({line, "\r"}, context.temp_allocator)) }
	event_has :: proc(s: ^Seen, what: string) -> bool {
		for e in s.events { if strings.contains(e, what) { return true } }
		return false
	}
	// told to the clients
	run(c, pane, `printf '\033]9;hi-nine\033\\'`)
	wait_for(t, &seen, `"body":"hi-nine"`, event_has)
	run(c, pane, `printf '\033]777;notify;T777;B777\033\\'`)
	wait_for(t, &seen, `"title":"T777"`, event_has)
	run(c, pane, `printf '\033]52;c;aGVsbG8=\033\\'`)
	wait_for(t, &seen, `"text":"hello"`, event_has)
	// recorded in the model
	run(c, pane, `printf '\033]9;4;1;40\033\\\033]7501;state=blocked:kind=question:id=q:app=agent\033\\\033]133;D;3\033\\'`)
	model_has :: proc(t: ^testing.T, c: ^Client, what: string) -> bool {
		began := time.tick_now()
		for time.tick_since(began) < BOUND {
			result, _ := client_call_wait(c, "session.list", "{}", BOUND, context.temp_allocator)
			if strings.contains(result, what) { return true }
			time.sleep(5 * time.Millisecond)
		}
		testing.expectf(t, false, "the model says %s", what)
		return false
	}
	model_has(t, c, `"progress":40`)
	model_has(t, c, `"state":"blocked"`)
	model_has(t, c, `"last_exit":3`)
	// answered by the server (seen through the terminal's echo; explicit bash because /bin/sh on Ubuntu is dash)
	run(c, pane, `bash -c 'printf "\033[?2026\$p"; read -rs -t 3 -d y a; echo "A:${a#?}"'`)
	wait_for(t, &seen, "A:[?2026;", output_has)
	run(c, pane, `bash -c 'printf "\033[?2027\$p"; read -rs -t 3 -d y a; echo "A:${a#?}"'`)
	wait_for(t, &seen, "A:[?2027;", output_has)
	run(c, pane, `bash -c 'printf "\033[?u"; read -rs -t 3 -d u a; echo "A:${a#?}u"'`)
	wait_for(t, &seen, "A:[?0u", output_has)
	// (drain the 2-byte ST ESC \ after OK so it does not prefix the next shell command in dash)
	run(c, pane, `bash -c 'printf "\033_Gi=31,s=1,v=1,a=q,t=d,f=24;AAAA\033\\"; read -rs -t 3 -d K a; read -rs -t 1 -n 2 _; echo "A:${a#?}K"'`)
	wait_for(t, &seen, "A:_Gi=31;OK", output_has)
	// (mode 2048 reports once when it is set, at the size then; the next report is the resize's)
	run(c, pane, `bash -c 'printf "\033[?2048h"; read -rs -t 3 -d t a; echo "A:${a#?}t"; read -rs -t 5 -d t b; echo "B:${b#?}t"'`)
	wait_for(t, &seen, "A:[48;24;80;", output_has)
	client_size(c, pane, {cols = 72, rows = 20})
	wait_for(t, &seen, "B:[48;20;72;", output_has)
	// (the theme changes once the mode is set: its printf's own bytes, not the command line's echo, say so)
	run(c, pane, `bash -c 'printf "\033[?2031h"; read -rs -t 5 -d n a; echo "A:${a#?}n"'`)
	wait_for(t, &seen, "\x1b[?2031h", output_has)
	call(t, c, "theme.set", `{"background":0,"foreground":16777215,"dark":true}`)
	call(t, c, "theme.set", `{"background":16777215,"foreground":0,"dark":false}`)
	wait_for(t, &seen, "A:[?997;2n", output_has)
}
