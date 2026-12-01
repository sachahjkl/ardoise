package ardoise

// What each pane's program says besides its output: its title (OSC 0/2), its folder (OSC 7), the program in the
// foreground, its status (OSC 7501), its progress (OSC 9;4), its bell, its exit, its notifications and its copies.
// Rex sends each as a block event of com.superlogical.terminal on the connection attached to the session.
//
// Events only tell changes, so a pane shown for the first time is asked once for its title, its processes, its
// statuses and its folder (pane_live_probe). The state is kept per block on the connection, under its lock, apart from
// the views: a model rebuilt from a new view (a split, a new tab) copies it again and loses nothing.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"

Pane_Live :: struct {
	title, pwd, program: string,                                             // owned
	status, status_kind, status_message, status_title, status_app: string,   // owned: the root record of OSC 7501
	progress:       int,    // -1 none, -2 indeterminate
	progress_error: bool,
	bell:           bool,   // rang since the person last typed in the pane
	exited:         bool,
	exit_code:      int,
	probed:         bool,   // its first values asked
}

@(private = "file")
live_of_locked :: proc(c: ^Conn, block_rex_id: string) -> ^Pane_Live {
	if l := c.live[block_rex_id]; l != nil { return l }
	heap := runtime.heap_allocator()
	l := new(Pane_Live, heap)
	l.progress = -1
	l.exit_code = -1
	c.live[strings.clone(block_rex_id, heap)] = l
	return l
}

pane_live_free :: proc(c: ^Conn) {
	heap := runtime.heap_allocator()
	for k, l in c.live {
		delete(k, heap)
		for s in ([]string{l.title, l.pwd, l.program, l.status, l.status_kind, l.status_message, l.status_title, l.status_app}) { delete(s, heap) }
		free(l, heap)
	}
	delete(c.live)
}

@(private = "file")
set :: proc(field: ^string, value: string) {
	heap := runtime.heap_allocator()
	delete(field^, heap)
	field^ = strings.clone(value, heap)
}

// The name a process goes by: the script an interpreter runs, else its first argument (-zsh: zsh), else its name.
program_name :: proc(p: json.Value) -> string {
	base :: proc(s: string) -> string { return s[strings.last_index_byte(s, '/') + 1:] }
	if s := json_text(p, "script"); s != "" { return base(s) }
	if a := strings.trim_left(json_text(p, "argv0"), "-"); a != "" { return base(a) }
	return json_text(p, "name")
}

// A folder as a program reports it: a file:// URL (OSC 7, with its host) or a path.
@(private = "file")
pwd_path :: proc(pwd: string) -> string {
	if !strings.has_prefix(pwd, "file://") { return pwd }
	rest := pwd[len("file://"):]
	if i := strings.index_byte(rest, '/'); i >= 0 { return rest[i:] }
	return rest
}

@(private = "file")
status_set :: proc(l: ^Pane_Live, rec: json.Value) {
	set(&l.status, json_text(rec, "state"))
	set(&l.status_kind, json_text(rec, "kind"))
	set(&l.status_message, json_text(rec, "msg"))
	set(&l.status_title, json_text(rec, "title"))
	set(&l.status_app, json_text(rec, "effective_app"))
}

// One block event of a terminal (Rex's block_event): the pane's state follows, and what the window must act on (a
// bell, a notification, a copy, an exit) goes to the interface's events.
pane_live_event :: proc(c: ^Conn, pl: json.Value) {
	bid := json_text(pl, "block_id")
	if bid == "" { return }
	p := json_field(pl, "payload")
	pane := rex_id_u32(bid)
	heap := runtime.heap_allocator()
	sync.lock(&c.lock)
	l := live_of_locked(c, bid)
	switch json_text(pl, "name") {
	case "title_changed":
		set(&l.title, json_text(p, "title"))
	case "pwd_changed":
		set(&l.pwd, pwd_path(json_text(p, "pwd")))
	case "process_changed":
		// (no ancestors: the foreground is the terminal's own program, the shell at its prompt)
		anc, _ := json_field(p, "ancestors").(json.Array)
		set(&l.program, len(anc) > 0 ? program_name(json_field(p, "foreground")) : "")
	case "program_status_changed":
		if json_text(p, "id") == "" { status_set(l, json_field(p, "record")) }
	case "program_status_removed":
		ids, _ := json_field(p, "ids").(json.Array)
		for id in ids { if s, is := id.(json.String); is && s == "" { status_set(l, nil) } }
	case "progress_report":
		switch json_text(p, "state") {
		case "set":           l.progress, l.progress_error = int(json_int(p, "progress")), false
		case "indeterminate": l.progress, l.progress_error = -2, false
		case "error":         l.progress_error = true
		case "remove":        l.progress, l.progress_error = -1, false
		}
	case "bell":
		l.bell = true
		append(&c.events, fmt.aprintf(`{{"event":"bell","pane":%d}}`, pane, allocator = heap))
	case "child_exited":
		l.exited, l.exit_code = true, int(json_int(p, "exit_code", -1))
		append(&c.events, fmt.aprintf(`{{"event":"exit","pane":%d,"code":%d}}`, pane, l.exit_code, allocator = heap))
	case "desktop_notification":
		append(&c.events, fmt.aprintf(`{{"event":"notify","pane":%d,"title":%s,"body":%s}}`, pane,
			json_quoted(json_text(p, "title")), json_quoted(json_text(p, "body")), allocator = heap))
	case "clipboard_written":
		if text := json_text(p, "text"); text != "" {
			append(&c.events, fmt.aprintf(`{{"event":"clipboard","pane":%d,"text":%s}}`, pane, json_quoted(text), allocator = heap))
		}
	}
	conn_rebuild_model_locked(c)
	sync.unlock(&c.lock)
	conn_wake(c)
}

// The person typed in the pane: its bell is answered.
pane_live_typed :: proc(c: ^Conn, block_rex_id: string) {
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	if l := c.live[block_rex_id]; l != nil && l.bell {
		l.bell = false
		conn_rebuild_model_locked(c)
	}
}

// Asks a pane shown for the first time for what its events only change. From any thread: the calls are queued.
pane_live_probe :: proc(c: ^Conn, session_rex_id, block_rex_id: string) {
	sync.lock(&c.lock)
	l := live_of_locked(c, block_rex_id)
	asked := l.probed
	l.probed = true
	sync.unlock(&c.lock)
	if asked { return }
	args := fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":{{}}}}`, json_quoted(session_rex_id), json_quoted(block_rex_id))
	Probe :: struct { c: ^Conn, block: string, method: string }
	for method in ([]string{"title", "process", "program_status", "pwd"}) {
		pr := new(Probe, runtime.heap_allocator())
		pr^ = {c, strings.clone(block_rex_id, runtime.heap_allocator()), method}
		conn_call(c, fmt.tprintf("com.superlogical.terminal.%s", method), args, proc(user: rawptr, res, ec, _em: string) {
			pr := (^Probe)(user)
			c := pr.c
			defer { delete(pr.block, runtime.heap_allocator()); free(pr, runtime.heap_allocator()) }
			if ec != "" { return }
			v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
			if err != nil { return }
			sync.lock(&c.lock)
			l := live_of_locked(c, pr.block)
			switch pr.method {
			case "title":
				set(&l.title, json_text(v, "title"))
			case "pwd":
				set(&l.pwd, pwd_path(json_text(v, "pwd")))
			case "process":
				fg, child := json_field(v, "foreground"), json_field(v, "child")
				own := fg == nil || child == nil || json_int(fg, "pid") == json_int(child, "pid")
				set(&l.program, own ? "" : program_name(fg))
			case "program_status":
				records, _ := json_field(v, "records").(json.Array)
				for rec in records { if json_text(rec, "id") == "" { status_set(l, rec) } }
			}
			conn_rebuild_model_locked(c)
			sync.unlock(&c.lock)
			conn_wake(c)
		}, pr)
	}
}

// The live state of a pane into the model's copy of it (the model's allocator).
pane_live_copy :: proc(p: ^Pane_M, l: ^Pane_Live) {
	if l == nil { return }
	if l.title != "" { p.title = strings.clone(l.title) }
	p.pwd = strings.clone(l.pwd)
	p.program = strings.clone(l.program)
	p.status = strings.clone(l.status)
	p.status_kind = strings.clone(l.status_kind)
	p.status_message = strings.clone(l.status_message)
	p.status_title = strings.clone(l.status_title)
	p.status_app = strings.clone(l.status_app)
	p.progress, p.progress_error = l.progress, l.progress_error
	p.bell, p.exited = l.bell, l.exited
	p.last_exit = l.exited ? l.exit_code : -1
}
