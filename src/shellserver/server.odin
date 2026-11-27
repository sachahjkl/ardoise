package shellserver

// The server: it listens, owns the panes, answers the clients' requests, streams each pane to the clients attached to
// it, and keeps the model on disk. Threads: the accept loop (serve's caller), one reader per pane (its PTY, parsed into
// its reference terminal, forwarded to its clients' queues), two per client (its frames read and answered; its queue
// written), and a broadcaster (the sessions' event, the state's file, the foreground programs, the idle end).

import "base:runtime"
import "core:crypto"
import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:log"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import pty "../pty"
import vt "../vt"

Server_Options :: struct {
	dir:        string,     // the runtime folder: the socket and the lock (runtime_dir)
	state_dir:  string,     // where the model is kept ("": nowhere, a test's)
	program:    string,     // "ardoise": TERM_PROGRAM, XTVERSION
	version:    string,
	vt_commit:  string,     // libghostty-vt's: a client of another one gets VT text, not snapshots
	shell:      []string,   // nil: the person's shell (pty.default_shell)
	env:        []string,   // more variables for every pane
	scrollback: int,        // lines (0: 10 000)
	idle_exit_ms: f64,      // the server ends after this long with no session and no client (0: never)
	spare:      bool,       // a shell started ahead per server: a new pane shows its prompt at once
	restore:    bool,       // the sessions of the state file brought back at the start
	login:      bool,       // the shell as a login shell
}

Theme :: struct {
	set:        bool,
	background, foreground, cursor: u32,   // 0xRRGGBB
	palette:    [256]u32,
	dark:       bool,
}

Server :: struct {
	opts:      Server_Options,
	lock:      sync.Mutex,
	sessions:  [dynamic]^Session,
	panes:     map[u32]^Pane,
	clients:   [dynamic]^Client_Conn,
	next_id:   u32,
	listener:  Listener,
	stopping:  bool,              // (atomic)
	changed:   bool,              // (atomic) the sessions' event is owed
	saved_dirty: bool,            // (atomic) the state file is owed
	wake:      sync.Sema,         // the broadcaster's
	theme:     Theme,
	trust:     [dynamic]string,   // the programs whose resume commands run (OSC 7577); none by default
	spare:     ^Pane,
	empty_since: time.Tick,       // no session and no client since then
	broadcaster: ^thread.Thread,
	started:   time.Tick,
}

// A client of the server: its link, its queue of frames, what it asked for.
Client_Conn :: struct {
	server:   ^Server,
	link:     ^Link,
	qlock:    sync.Mutex,
	qcond:    sync.Cond,
	queue:    [dynamic][]u8,    // whole frames, header included
	queued:   int,              // their bytes
	closed:   bool,
	subscribed: bool,           // the sessions' events and the panes' come to it
	resync:   [dynamic]u32,     // panes whose output was dropped: a snapshot is owed
	name:     string,
	snapshots: bool,            // its libghostty-vt is the server's: snapshots, else VT text
	writer:   ^thread.Thread,
	reader:   ^thread.Thread,
}

QUEUE_MOST :: 16 << 20   // a client's backlog past which a pane's output is dropped for a snapshot
SCROLLBACK_DEFAULT :: 10_000
CONTINUATION_MOST :: 4 << 20   // (a snapshot taken mid-sequence carries it: an image's chunk, a long OSC)
STATE_FILE :: "state.json"

// Runs the server until it is stopped (server.stop, the idle end). False: it could not listen (another server holds the
// folder: `already` says so).
serve :: proc(o: Server_Options) -> (ok: bool, already: bool) {
	// (a folder unusable is said on the standard error: the server has no window, and its starter only sees no answer)
	vt.png_decoder_install()   // (kitty images sent as PNG: stored by the panes' terminals, carried by snapshots)
	s := new(Server)
	s.opts = o
	if s.opts.scrollback == 0 { s.opts.scrollback = SCROLLBACK_DEFAULT }
	s.panes = make(map[u32]^Pane)
	s.started = time.tick_now()
	s.empty_since = time.tick_now()
	ls, why := listen(o.dir)
	if why != "" {
		free(s)
		if why == Listen_Held { return false, true }
		fmt.eprintfln("%s server: %s", o.program, why)
		return false, false
	}
	s.listener = ls
	sync.lock(&s.lock)
	if o.restore { state_load(s) }
	if o.spare { spare_start(s) }
	sync.unlock(&s.lock)
	s.broadcaster = thread.create_and_start_with_poly_data(s, broadcaster)
	for !sync.atomic_load(&s.stopping) {
		l, got := accept(&s.listener)
		if !got { break }
		if sync.atomic_load(&s.stopping) { link_destroy(l); break }
		client_start(s, l)
	}
	server_end(s)
	return true, false
}

// A server's end: the state written, every pane hung up, every client let go.
@(private = "file")
server_end :: proc(s: ^Server) {
	sync.atomic_store(&s.stopping, true)
	sync.post(&s.wake)
	thread.join(s.broadcaster)
	thread.destroy(s.broadcaster)
	sync.lock(&s.lock)
	state_save(s)
	clients := make([dynamic]^Client_Conn, context.temp_allocator)
	append(&clients, ..s.clients[:])
	panes := make([dynamic]^Pane, context.temp_allocator)
	for _, p in s.panes { append(&panes, p) }
	sync.unlock(&s.lock)
	for c in clients { client_close(c) }
	for p in panes { pty.hangup(p.pty); pty.interrupt(p.pty) }
	// (each reader ends: a bounded wait for them)
	for i := 0; i < 1000; i += 1 {
		sync.lock(&s.lock)
		left := len(s.panes)
		sync.unlock(&s.lock)
		if left == 0 { break }
		time.sleep(2 * time.Millisecond)
	}
	listen_close(&s.listener)
}

// Asks the server to end (from a request's thread or the broadcaster).
server_stop :: proc(s: ^Server) {
	if sync.atomic_exchange(&s.stopping, true) { return }
	sync.post(&s.wake)
	// (the accept loop waits on the listener: a connection of its own ends the wait)
	if l, ok := connect(s.opts.dir); ok { link_destroy(l) }
}

// The model changed: the clients are told (by the broadcaster, coalesced), and the state is written.
changed :: proc(s: ^Server) {
	sync.atomic_store(&s.changed, true)
	sync.atomic_store(&s.saved_dirty, true)
	sync.post(&s.wake)
}

next_id :: proc(s: ^Server) -> u32 {
	s.next_id += 1
	return s.next_id
}

////////////////////////////////
// Panes

// A new pane: its shell (or `command`) started in `dir` at `size`. Under the server's lock. The spare is taken when it
// fits (the shell, its folder).
pane_start :: proc(s: ^Server, dir: string, command: []string, size: Size, keep := false) -> ^Pane {
	if sp := s.spare; sp != nil && command == nil && (dir == "" || dir == sp.dir) && !sp.exited {
		s.spare = nil
		sp.spare = false
		sync.lock(&sp.lock)
		pane_resize(sp, size)
		sync.unlock(&sp.lock)
		// (another spare, started off the request's thread)
		thread.run_with_poly_data(s, proc(s: ^Server) {
			sync.lock(&s.lock)
			if s.spare == nil && !sync.atomic_load(&s.stopping) { spare_start(s) }
			sync.unlock(&s.lock)
		})
		return sp
	}
	return pane_new(s, dir, command, size, false, keep)
}

// (under the server's lock)
spare_start :: proc(s: ^Server) {
	s.spare = pane_new(s, home_dir(), nil, {cols = 80, rows = 24}, true, false)
}

@(private = "file")
pane_new :: proc(s: ^Server, dir: string, command: []string, size: Size, spare, keep: bool) -> ^Pane {
	context.allocator = runtime.heap_allocator()
	p := new(Pane)
	p.id, p.server, p.spare, p.keep = next_id(s), s, spare, keep
	p.refs = 1   // (its reader's)
	p.size = size
	if p.size.cols == 0 { p.size.cols, p.size.rows = 80, 24 }
	p.progress, p.last_exit = -1, -1
	p.dir = strings.clone(dir != "" ? dir : home_dir())
	if command != nil {
		p.command = make([]string, len(command))
		for c, i in command { p.command[i] = strings.clone(c) }
	}
	p.token = token_new()
	all := make([dynamic]string, context.temp_allocator)
	append(&all, fmt.tprintf("ARDOISE_PANE=%d", p.id), fmt.tprintf("OSC7577_TOKEN=%s", p.token))
	append(&all, ..s.opts.env)
	env := pty.environment(nil, s.opts.program, s.opts.version, all[:], context.temp_allocator)
	cmd := p.command != nil ? p.command : s.opts.shell
	started, err := pty.start({command = cmd, dir = p.dir, env = env, cols = p.size.cols, rows = p.size.rows, cell_w = p.size.cell_w, cell_h = p.size.cell_h, login = s.opts.login && cmd == nil})
	if err != .None {
		log.errorf("shellserver: the pane's program did not start: %v", err)
		pane_free(p)   // (never seen by anyone)
		return nil
	}
	p.pty = started
	vt.terminal_new(nil, &p.term, p.size.cols, p.size.rows)
	lines := uint(s.opts.scrollback)
	vt.terminal_set(p.term, vt.TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines)
	most := uint(CONTINUATION_MOST)
	vt.terminal_set(p.term, vt.TERMINAL_OPT_CONTINUATION_MAX_BYTES, &most)
	pane_effects(p)
	if s.theme.set { pane_colors(p, &s.theme) }
	s.panes[p.id] = p
	p.reader = thread.create_and_start_with_poly_data(p, pane_read, self_cleanup = true)
	return p
}

// (the pane's own: under no lock but its reader's end)
pane_free :: proc(p: ^Pane) {
	context.allocator = runtime.heap_allocator()
	if p.pty != nil { pty.destroy(p.pty) }
	if p.term != nil { vt.terminal_free(p.term) }
	delete(p.title); delete(p.pwd); delete(p.program); delete(p.dir); delete(p.token)
	delete(p.effects.xtversion)
	for c in p.command { delete(c) }
	delete(p.command)
	for &st in p.statuses { status_free(&st) }
	delete(p.statuses)
	delete(p.attached)
	delete(p.waiters)
	resume_free(&p.resume)
	delete(p.ring.data)
	free(p)
}

// The pane's thread: the PTY drained, parsed into the reference terminal and forwarded, block by block, until the
// program ends; then the pane's end.
@(private = "file")
pane_read :: proc(p: ^Pane) {
	buf := make([]u8, 64 * 1024)
	defer delete(buf)
	for {
		n, ok := pty.read(p.pty, buf)
		if !ok { break }
		data := buf[:n]
		sync.lock(&p.lock)
		start := p.offset
		vt.terminal_vt_write(p.term, raw_data(data), uint(n))
		p.offset += u64(n)
		ring_put(&p.ring, data, p.offset)
		for a in p.attached { enqueue_output(a.client, p.id, start, data) }
		sync.unlock(&p.lock)
	}
	exit := pty.wait(p.pty)
	pane_ended(p, exit)
}

// The program ended: the waiters answered, the pane taken out of its tab (unless it is kept), the clients told.
@(private = "file")
pane_ended :: proc(p: ^Pane, exit: pty.Exit) {
	s := p.server
	sync.lock(&s.lock)
	sync.lock(&p.lock)
	p.exited, p.exit_code = true, exit.code
	for w in p.waiters {
		text := ""
		if w.capture { text = capture_text(p, vt.FORMATTER_FORMAT_PLAIN, context.temp_allocator) }
		reply(w.client, w.id, fmt.tprintf(`{{"pane":%d,"exit_code":%d,"output":%s}}`, p.id, exit.code, json_quote(text)))
	}
	clear(&p.waiters)
	for a in p.attached { enqueue_event(a.client, fmt.tprintf(`{{"event":"exit","pane":%d,"code":%d}}`, p.id, exit.code)) }
	keep := p.keep && !sync.atomic_load(&s.stopping)
	sync.unlock(&p.lock)
	if s.spare == p { s.spare = nil }
	if !keep { pane_forget(s, p) }
	changed(s)
	sync.unlock(&s.lock)
	if !keep { pane_release(p) }
}

// The pane out of the model: its tab's layout, its tab if it was the last, its session if it had no tab left. Under
// the server's lock.
pane_forget :: proc(s: ^Server, p: ^Pane) {
	delete_key(&s.panes, p.id)
	for si := len(s.sessions) - 1; si >= 0; si -= 1 {
		sess := s.sessions[si]
		for ti := len(sess.tabs) - 1; ti >= 0; ti -= 1 {
			t := sess.tabs[ti]
			if leaf, _ := node_find(t.root, p.id); leaf == nil { continue }
			t.root = node_remove(t.root, p.id)
			if t.root == nil {
				ordered_remove(&sess.tabs, ti)
				if sess.active == t.id { sess.active = len(sess.tabs) > 0 ? sess.tabs[min(ti, len(sess.tabs) - 1)].id : 0 }
				tab_free(t)
			} else if t.active == p.id {
				left := make([dynamic]u32, context.temp_allocator)
				node_panes(t.root, &left)
				t.active = left[0]
			}
		}
		if len(sess.tabs) == 0 {
			ordered_remove(&s.sessions, si)
			session_free(sess)
		}
	}
	if len(s.sessions) == 0 { s.empty_since = time.tick_now() }
}

// Hangs the pane's program up: its reader ends, and the pane with it.
pane_close :: proc(p: ^Pane) {
	p.keep = false
	pty.hangup(p.pty)
	pty.interrupt(p.pty)
}

// The pane's size: the smallest its clients give (a client gone gave its vote back). Under the pane's lock.
pane_fit :: proc(p: ^Pane) {
	want := Size{}
	for a in p.attached {
		if a.size.cols == 0 { continue }
		if want.cols == 0 {
			want = a.size
		} else {
			want.cols, want.rows = min(want.cols, a.size.cols), min(want.rows, a.size.rows)
			want.cell_w, want.cell_h = max(want.cell_w, a.size.cell_w), max(want.cell_h, a.size.cell_h)
		}
	}
	if want.cols == 0 || want == p.size { return }
	pane_resize(p, want)
}

// (under the pane's lock)
pane_resize :: proc(p: ^Pane, size: Size) {
	if size.cols == 0 || size.rows == 0 { return }
	p.size = size
	vt.terminal_resize(p.term, size.cols, size.rows, u32(size.cell_w), u32(size.cell_h))
	pty.resize(p.pty, size.cols, size.rows, size.cell_w, size.cell_h)
	// (in the stream's order: what the program writes next is at this size)
	for a in p.attached { enqueue_size(a.client, p.id, size) }
}

pane_colors :: proc(p: ^Pane, t: ^Theme) {
	bg, fg, cur := vt.rgb_of(t.background), vt.rgb_of(t.foreground), vt.rgb_of(t.cursor)
	vt.terminal_set(p.term, vt.TERMINAL_OPT_COLOR_BACKGROUND, &bg)
	vt.terminal_set(p.term, vt.TERMINAL_OPT_COLOR_FOREGROUND, &fg)
	vt.terminal_set(p.term, vt.TERMINAL_OPT_COLOR_CURSOR, &cur)
	pal: [256]vt.Color_Rgb
	for x, i in t.palette { pal[i] = vt.rgb_of(x) }
	vt.terminal_set(p.term, vt.TERMINAL_OPT_COLOR_PALETTE, &pal)
}

// The terminal's text (plain, VT or HTML), its scrollback with it. Under the pane's lock.
capture_text :: proc(p: ^Pane, format: vt.Formatter_Format, allocator := context.allocator) -> string {
	f: vt.Formatter
	if vt.formatter_terminal_new(nil, &f, p.term) != vt.SUCCESS { return "" }
	defer vt.formatter_free(f)
	unwrap := true
	vt.formatter_set(f, vt.FORMATTER_OPT_UNWRAP, &unwrap)
	fmt_ := format
	vt.formatter_set(f, vt.FORMATTER_OPT_EMIT, &fmt_)
	out := make([dynamic]u8, allocator)
	vt.formatter_format(f, vt.writer_of(&out))
	return string(out[:])
}

// A pane's snapshot, as libghostty-vt encodes it. Under the pane's lock.
snapshot_of :: proc(p: ^Pane, allocator := context.allocator) -> []u8 {
	out := make([dynamic]u8, allocator)
	if vt.snapshot_encode(p.term, vt.writer_of(&out)) != vt.SUCCESS { delete(out); return nil }
	return out[:]
}

////////////////////////////////
// The pane's effects (on its reader thread, under its lock)

@(private = "file")
pane_effects :: proc(p: ^Pane) {
	p.effects = {
		user = p,
		xtversion = fmt.aprintf("%s %s", p.server.opts.program, p.server.opts.version, allocator = runtime.heap_allocator()),
		write_pty = proc(user: rawptr, data: []u8) { pty.write((^Pane)(user).pty, data) },
		bell = proc(user: rawptr) {
			p := (^Pane)(user)
			p.bell = true
			for a in p.attached { enqueue_event(a.client, fmt.tprintf(`{{"event":"bell","pane":%d}}`, p.id)) }
			changed(p.server)
		},
		title_changed = proc(user: rawptr, title: string) {
			p := (^Pane)(user)
			set_text(&p.title, title)
			changed(p.server)
		},
		pwd_changed = proc(user: rawptr, pwd: string) {
			p := (^Pane)(user)
			set_text(&p.pwd, path_of_url(pwd))
			changed(p.server)
		},
		clipboard_write = proc(user: rawptr, location: vt.Clipboard_Location, text: string) -> bool {
			p := (^Pane)(user)
			for a in p.attached { enqueue_event(a.client, fmt.tprintf(`{{"event":"clipboard","pane":%d,"text":%s}}`, p.id, json_quote(text))) }
			return len(p.attached) > 0
		},
		notification = proc(user: rawptr, title, body: string) {
			p := (^Pane)(user)
			for a in p.attached { enqueue_event(a.client, fmt.tprintf(`{{"event":"notify","pane":%d,"title":%s,"body":%s}}`, p.id, json_quote(title), json_quote(body))) }
		},
		progress = proc(user: rawptr, state: vt.Terminal_Progress_State, percent: int) {
			p := (^Pane)(user)
			switch state {
			case vt.TERMINAL_PROGRESS_STATE_REMOVE:        p.progress, p.progress_error = -1, false
			case vt.TERMINAL_PROGRESS_STATE_INDETERMINATE: p.progress, p.progress_error = -2, false
			case vt.TERMINAL_PROGRESS_STATE_ERROR:         p.progress, p.progress_error = max(percent, 0), true
			case:                                          p.progress, p.progress_error = clamp(percent, 0, 100), false
			}
			changed(p.server)
		},
		program_status = proc(user: rawptr, st: ^vt.Terminal_Program_Status) {
			status_report((^Pane)(user), st)
			changed((^Pane)(user).server)
		},
		semantic_prompt = proc(user: rawptr, e: ^vt.Terminal_Semantic_Prompt) {
			p := (^Pane)(user)
			if e.kind == vt.SEMANTIC_PROMPT_COMMAND_END && e.has_exit_code {
				p.last_exit = int(e.exit_code)
				changed(p.server)
			}
		},
		unknown = proc(user: rawptr, seq: ^vt.Terminal_Unknown_Sequence) {
			p := (^Pane)(user)
			if seq.tag != vt.TERMINAL_UNKNOWN_SEQUENCE_OSC || seq.value.osc.truncated { return }
			body := vt.text(seq.value.osc.content)
			if strings.has_prefix(body, "7577;") {
				if resume_report(p, body[5:], time.now()) { changed(p.server) }
			}
		},
		color_scheme = proc(user: rawptr) -> (vt.Color_Scheme, bool) {
			t := &(^Pane)(user).server.theme
			if !t.set { return {}, false }
			return vt.Color_Scheme(t.dark ? vt.COLOR_SCHEME_DARK : vt.COLOR_SCHEME_LIGHT), true
		},
		size = proc(user: rawptr) -> (vt.Size_Report_Size, bool) {
			p := (^Pane)(user)
			return {rows = p.size.rows, columns = p.size.cols, cell_width = u32(p.size.cell_w), cell_height = u32(p.size.cell_h)}, true
		},
	}
	vt.effects_install(p.term, &p.effects)
}

// OSC 7501: a record per id, replaced; "clear" removes it.
@(private = "file")
status_report :: proc(p: ^Pane, st: ^vt.Terminal_Program_Status) {
	id := vt.text(st.id)
	at := -1
	for r, i in p.statuses { if r.id == id { at = i } }
	if st.state == vt.PROGRAM_STATUS_STATE_CLEAR {
		if at >= 0 { status_free(&p.statuses[at]); ordered_remove(&p.statuses, at) }
		return
	}
	names := [?]string{"idle", "working", "done", "blocked", "error"}
	kinds := [?]string{"", "permission", "question", "auth"}
	r := Status{
		id = strings.clone(id), state = strings.clone(names[clamp(int(st.state), 0, len(names) - 1)]),
		kind = strings.clone(kinds[clamp(int(st.kind), 0, len(kinds) - 1)]),
		app = strings.clone(vt.text(st.app)), title = strings.clone(vt.text(st.title)), message = strings.clone(vt.text(st.message)),
		progress = int(st.progress),
	}
	if at >= 0 { status_free(&p.statuses[at]); p.statuses[at] = r } else { append(&p.statuses, r) }
}

status_free :: proc(st: ^Status) {
	delete(st.id); delete(st.state); delete(st.kind); delete(st.app); delete(st.title); delete(st.message)
}

// file://host/path -> /path (percent-decoded); anything else as it is.
path_of_url :: proc(url: string) -> string {
	if !strings.has_prefix(url, "file://") { return url }
	rest := url[7:]
	slash := strings.index_byte(rest, '/')
	if slash < 0 { return "" }
	path := rest[slash:]
	b := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(path); i += 1 {
		if path[i] == '%' && i + 2 < len(path) {
			hi, lo := hex_digit(path[i + 1]), hex_digit(path[i + 2])
			if hi >= 0 && lo >= 0 { strings.write_byte(&b, u8(hi * 16 + lo)); i += 2; continue }
		}
		strings.write_byte(&b, path[i])
	}
	s := strings.to_string(b)
	when ODIN_OS == .Windows { if len(s) >= 3 && s[0] == '/' && s[2] == ':' { s = s[1:] } }
	return s
}

@(private = "file")
hex_digit :: proc(c: u8) -> int {
	switch c {
	case '0' ..= '9': return int(c - '0')
	case 'a' ..= 'f': return int(c - 'a' + 10)
	case 'A' ..= 'F': return int(c - 'A' + 10)
	}
	return -1
}

// A random token for OSC 7577: 32 characters of base64url, 192 bits.
token_new :: proc() -> string {
	raw: [24]u8
	crypto.rand_bytes(raw[:])
	s, _ := base64.encode(raw[:], base64.ENC_URL_TABLE, runtime.heap_allocator())
	return s
}

home_dir :: proc() -> string {
	when ODIN_OS == .Windows {
		return os.get_env("USERPROFILE", context.temp_allocator)
	} else {
		return os.get_env("HOME", context.temp_allocator)
	}
}

////////////////////////////////
// The broadcaster

@(private = "file")
broadcaster :: proc(s: ^Server) {
	last_save, last_poll := time.tick_now(), time.tick_now()
	for !sync.atomic_load(&s.stopping) {
		_ = sync.sema_wait_with_timeout(&s.wake, 250 * time.Millisecond)
		if sync.atomic_load(&s.stopping) { break }
		// (coalesced: a burst of titles from a flood is one event per few milliseconds)
		time.sleep(5 * time.Millisecond)
		if time.tick_since(last_poll) > 500 * time.Millisecond {
			last_poll = time.tick_now()
			programs_poll(s)
		}
		if sync.atomic_exchange(&s.changed, false) {
			sync.lock(&s.lock)
			event := sessions_event(s)
			for c in s.clients { if c.subscribed { enqueue_event(c, event) } }
			sync.unlock(&s.lock)
		}
		if sync.atomic_load(&s.saved_dirty) && time.tick_since(last_save) > time.Second {
			sync.atomic_store(&s.saved_dirty, false)
			last_save = time.tick_now()
			sync.lock(&s.lock)
			state_save(s)
			sync.unlock(&s.lock)
		}
		// the idle end: no session, no client, for a while
		if s.opts.idle_exit_ms > 0 {
			sync.lock(&s.lock)
			empty := len(s.sessions) == 0 && len(s.clients) == 0
			if !empty { s.empty_since = time.tick_now() }
			idle := time.duration_milliseconds(time.tick_since(s.empty_since))
			sync.unlock(&s.lock)
			if empty && idle > s.opts.idle_exit_ms { server_stop(s) }
		}
		free_all(context.temp_allocator)
	}
}

// What runs in each pane: its foreground program's name, read from the system.
@(private = "file")
programs_poll :: proc(s: ^Server) {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	for _, p in s.panes {
		if p.exited || p.spare { continue }
		f, ok := pty.foreground(p.pty, context.temp_allocator)
		if !ok { continue }
		sync.lock(&p.lock)
		if f.name != p.program { set_text(&p.program, f.name); sync.atomic_store(&s.changed, true) }
		if f.dir != "" && f.dir != p.dir { set_text(&p.dir, f.dir); sync.atomic_store(&s.changed, true); sync.atomic_store(&s.saved_dirty, true) }
		sync.unlock(&p.lock)
	}
}

////////////////////////////////
// JSON

json_quote :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	json_quote_into(&b, s)
	return strings.to_string(b)
}

json_quote_into :: proc(b: ^strings.Builder, s: string) {
	strings.write_byte(b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '"':  strings.write_string(b, "\\\"")
		case '\\': strings.write_string(b, "\\\\")
		case '\n': strings.write_string(b, "\\n")
		case '\r': strings.write_string(b, "\\r")
		case '\t': strings.write_string(b, "\\t")
		case:
			if c < 0x20 || c == 0x7f { fmt.sbprintf(b, "\\u%04x", c) } else { strings.write_byte(b, c) }
		}
	}
	strings.write_byte(b, '"')
}

// The value at `key` of a JSON object (nil: none).
field :: proc(v: json.Value, key: string) -> json.Value {
	obj, is := v.(json.Object)
	if !is { return nil }
	return obj[key]
}

field_int :: proc(v: json.Value, key: string, default: i64 = 0) -> i64 {
	#partial switch x in field(v, key) {
	case json.Integer: return x
	case json.Float:   return i64(x)
	}
	return default
}

field_text :: proc(v: json.Value, key: string, default := "") -> string {
	if x, is := field(v, key).(json.String); is { return x }
	return default
}

field_bool :: proc(v: json.Value, key: string, default := false) -> bool {
	if x, is := field(v, key).(json.Boolean); is { return x }
	return default
}

field_strings :: proc(v: json.Value, key: string, allocator := context.temp_allocator) -> []string {
	arr, is := field(v, key).(json.Array)
	if !is { return nil }
	out := make([dynamic]string, allocator)
	for x in arr { if t, ok := x.(json.String); ok { append(&out, t) } }
	return out[:]
}
