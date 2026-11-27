package ardoise

// The window's link to its server (shellserver's client). Its thread connects, or starts the server and connects,
// then subscribes to the sessions' events; it begins before the window opens (main). The client's reader feeds each
// pane's screen and swaps the model; a sender thread writes what the interface asks (keys, sizes, requests): the
// interface never touches the socket. src/md/features/attach.md.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import "gt:process"
import ss "shellserver"
import termview "termview"

Conn_State :: enum u8 {
	Connecting,   // the first link on its way (the server started if none answered)
	Ready,
	Lost,         // the link ended: the thread tries again, the panes resume from their offsets
	Refused,      // another protocol: Conn.why says which side to update
}

Out_Kind :: enum u8 { Request, Input, Size, Stop }

Out :: struct {
	kind:   Out_Kind,
	pane:   u32,
	data:   string,   // owned: the bytes typed, the method's params
	method: string,   // (a constant)
	size:   ss.Size,
	done:   ss.Reply_Proc,
	user:   rawptr,
}

// A connection event the interface takes (bell, notify, clipboard, exit): its JSON, owned.
Conn :: struct {
	remote:   string,          // ssh://user@host, or "" (this computer)
	state:    Conn_State,      // (atomic)
	why:      string,          // why it was refused (owned)
	client:   ^ss.Client,      // (the connection thread's; the sender's while Ready)
	worker:   ^thread.Thread,
	sender:   ^thread.Thread,
	stopping: bool,            // (atomic)
	// what the interface asks, in order
	out_lock: sync.Mutex,
	out_cond: sync.Cond,
	outbox:   [dynamic]Out,
	// shared with the interface (under lock)
	lock:     sync.Mutex,
	model:    ^Model,          // the last sessions' event (nil: none yet)
	serial:   u64,             // models given so far
	panes:    map[u32]^Pane_View,
	graveyard: [dynamic]^Pane_View,   // detached, freed once the reader holds none (model_take)
	events:   [dynamic]string, // what came besides the model
	estimate: ss.Size,         // the grid a first attach asks, before a frame measured one
	shown:    u32,             // the session the window shows (0: the first)
	asked_session: bool,       // a session was asked for an empty server
	// waking the interface
	wake:     proc(user: rawptr),
	wake_user: rawptr,
	wake_owed: bool,           // (atomic) a wake is on its way
	connected_ms: f64,
}

// Starts the connection's thread: the server reached (started when none answers) while the window opens.
conn_start :: proc(remote: string) -> ^Conn {
	context.allocator = runtime.heap_allocator()
	c := new(Conn)
	c.remote = strings.clone(remote)
	c.panes = make(map[u32]^Pane_View)
	c.estimate = {cols = 100, rows = 30}
	c.worker = thread.create_and_start_with_poly_data(c, conn_run)
	c.sender = thread.create_and_start_with_poly_data(c, conn_send)
	trace_mark(.Server_Asked)
	return c
}

conn_stop :: proc(c: ^Conn) {
	if c == nil { return }
	sync.atomic_store(&c.stopping, true)
	conn_out(c, {kind = .Stop})
	thread.join(c.sender)
	thread.destroy(c.sender)
	if cl := c.client; cl != nil { cl.link.close(cl.link) }
	thread.join(c.worker)
	thread.destroy(c.worker)
	if c.client != nil { ss.client_destroy(c.client) }
	context.allocator = runtime.heap_allocator()
	for _, pv in c.panes { pane_view_free(pv) }
	delete(c.panes)
	for pv in c.graveyard { pane_view_free(pv) }
	delete(c.graveyard)
	model_free(c.model)
	for e in c.events { delete(e) }
	delete(c.events)
	for o in c.outbox { delete(o.data) }
	delete(c.outbox)
	delete(c.remote)
	delete(c.why)
	free(c)
}

// The interface is woken once per burst: the first output after a frame posts a wake, the frame takes it back.
conn_wake :: proc(c: ^Conn) {
	if c.wake == nil || sync.atomic_exchange(&c.wake_owed, true) { return }
	c.wake(c.wake_user)
}

// What the interface asks: in order, sent by the sender's thread.
conn_out :: proc(c: ^Conn, o: Out) {
	sync.lock(&c.out_lock)
	append(&c.outbox, o)
	sync.cond_signal(&c.out_cond)
	sync.unlock(&c.out_lock)
}

conn_call :: proc(c: ^Conn, method: string, params := "{}", done: ss.Reply_Proc = nil, user: rawptr = nil) {
	conn_out(c, {kind = .Request, method = method, data = strings.clone(params, runtime.heap_allocator()), done = done, user = user})
}

conn_input :: proc(c: ^Conn, pane: u32, bytes: string) {
	conn_out(c, {kind = .Input, pane = pane, data = strings.clone(bytes, runtime.heap_allocator())})
}

conn_size :: proc(c: ^Conn, pane: u32, size: ss.Size) { conn_out(c, {kind = .Size, pane = pane, size = size}) }

@(private = "file")
conn_send :: proc(c: ^Conn) {
	context.allocator = runtime.heap_allocator()
	batch := make([dynamic]Out)
	defer delete(batch)
	for {
		sync.lock(&c.out_lock)
		for len(c.outbox) == 0 { sync.cond_wait(&c.out_cond, &c.out_lock) }
		// (while there is no link, what waits stays: sent once it comes, the keys typed meanwhile in their order)
		cl := sync.atomic_load(&c.state) == .Ready ? c.client : nil
		stop := false
		clear(&batch)
		for o in c.outbox { if o.kind == .Stop { stop = true } }
		if cl != nil || stop {
			append(&batch, ..c.outbox[:])
			clear(&c.outbox)
		}
		sync.unlock(&c.out_lock)
		if cl == nil && !stop { time.sleep(5 * time.Millisecond); continue }
		for o in batch {
			if cl != nil {
				switch o.kind {
				case .Request: ss.client_call(cl, o.method, o.data, o.done, o.user)
				case .Input:   ss.client_input(cl, o.pane, transmute([]u8)o.data)
				case .Size:    ss.client_size(cl, o.pane, o.size)
				case .Stop:
				}
			}
			delete(o.data)
		}
		if stop { return }
		free_all(context.temp_allocator)
	}
}

// The executable that is the server: this program, `server`. (Read once per start of the server.)
@(private = "file")
server_command :: proc() -> []string {
	cmd := make([]string, 2, context.temp_allocator)
	cmd[0], cmd[1] = process.executable_path(context.temp_allocator), "server"
	return cmd
}

@(private = "file")
conn_hello :: proc() -> ss.Hello { return {client = "window", program = APP_NAME, version = APP_VERSION, vt = VT_COMMIT} }

// The connection's thread: connected (the server started if needed), subscribed, the first session asked for an
// empty server; after a loss, again, with backoff, the panes resuming from their offsets.
@(private = "file")
conn_run :: proc(c: ^Conn) {
	context.allocator = runtime.heap_allocator()
	tries := 0
	for !sync.atomic_load(&c.stopping) {
		cl: ^ss.Client
		why: string
		if c.remote == "" {
			cl, why = ss.client_connect(ss.runtime_dir(APP_NAME, context.temp_allocator), conn_hello(), conn_hooks(c), server_command())
		} else {
			cl, why = remote_connect(c, conn_hello(), conn_hooks(c))
		}
		if cl == nil {
			if strings.contains(why, "update") {
				sync.lock(&c.lock)
				delete(c.why)
				c.why = strings.clone(why)
				sync.unlock(&c.lock)
				sync.atomic_store(&c.state, .Refused)
				conn_wake(c)
				return
			}
			tries += 1
			sync.atomic_store(&c.state, tries == 1 ? .Connecting : .Lost)
			conn_wake(c)
			for wait := min(50 << uint(min(tries, 6)), 3000); wait > 0 && !sync.atomic_load(&c.stopping); wait -= 10 { time.sleep(10 * time.Millisecond) }
			continue
		}
		trace_mark(.Server_Up)
		tries = 0
		c.client = cl
		sync.atomic_store(&c.state, .Ready)
		ss.client_call(cl, "events.subscribe")
		// (the panes this window had: their streams again, from where they stopped)
		sync.lock(&c.lock)
		for _, pv in c.panes { if pv.attached { pane_attach_send(c, pv, resume = true) } }
		sync.unlock(&c.lock)
		conn_wake(c)
		// (the reader runs until the link ends; this thread waits for it)
		for sync.atomic_load(&c.state) == .Ready && !sync.atomic_load(&c.stopping) { time.sleep(20 * time.Millisecond) }
		if sync.atomic_load(&c.stopping) { return }
		c.client = nil
		ss.client_destroy(cl)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
conn_hooks :: proc(c: ^Conn) -> ss.Client_Hooks {
	return {
		user = c,
		output = proc(user: rawptr, pane: u32, offset: u64, data: []u8) {
			c := (^Conn)(user)
			pv := pane_hold(c, pane)
			if pv == nil { return }
			defer pane_unhold(pv)
			termview.screen_feed(&pv.screen, data)
			sync.atomic_store(&pv.offset, offset + u64(len(data)))
			trace_mark(.First_Bytes)
			conn_wake(c)
		},
		snapshot = proc(user: rawptr, pane: u32, offset: u64, cols, rows: u16, native: bool, data: []u8) {
			c := (^Conn)(user)
			pv := pane_hold(c, pane)
			if pv == nil { return }
			defer pane_unhold(pv)
			termview.screen_load(&pv.screen, data, native, int(cols), int(rows))
			sync.atomic_store(&pv.size_cols, int(cols))
			sync.atomic_store(&pv.size_rows, int(rows))
			sync.atomic_store(&pv.offset, offset)
			sync.atomic_store(&pv.loaded, true)
			conn_wake(c)
		},
		size = proc(user: rawptr, pane: u32, size: ss.Size) {
			c := (^Conn)(user)
			pv := pane_hold(c, pane)
			if pv == nil { return }
			defer pane_unhold(pv)
			termview.screen_resize(&pv.screen, int(size.cols), int(size.rows), {int(size.cell_w), int(size.cell_h)})
			sync.atomic_store(&pv.size_cols, int(size.cols))
			sync.atomic_store(&pv.size_rows, int(size.rows))
			conn_wake(c)
		},
		event = proc(user: rawptr, event: string) {
			c := (^Conn)(user)
			v, err := json.parse_string(event, parse_integers = true, allocator = context.temp_allocator)
			if err != nil { return }
			if json_text(v, "event") == "sessions" {
				m := model_parse(json_field(v, "data"), c.remote)
				if m == nil { return }
				sync.lock(&c.lock)
				c.serial += 1
				m.serial = c.serial
				old := c.model
				c.model = m
				empty := len(m.sessions) == 0
				ask := empty && !c.asked_session
				if ask { c.asked_session = true }
				if !empty { conn_preattach(c, m) }
				sync.unlock(&c.lock)
				model_free(old)
				if ask { conn_call(c, "session.new", fmt.tprintf(`{{"cols":%d,"rows":%d}}`, c.estimate.cols, c.estimate.rows)) }
			} else {
				sync.lock(&c.lock)
				append(&c.events, strings.clone(event, runtime.heap_allocator()))
				sync.unlock(&c.lock)
			}
			conn_wake(c)
		},
		lost = proc(user: rawptr) {
			c := (^Conn)(user)
			sync.atomic_store(&c.state, .Lost)
			conn_wake(c)
		},
	}
}

// (under the lock, on the reader: the first model) The panes of the session shown, attached at once: by the
// window's first frame their screens have the prompt.
@(private = "file")
conn_preattach :: proc(c: ^Conn, m: ^Model) {
	if c.shown != 0 && model_session(m, c.shown) != nil { return }
	if len(c.panes) > 0 { return }
	s := &m.sessions[0]
	c.shown = s.id
	t := session_tab(s, s.active)
	if t == nil { return }
	ids := make([dynamic]u32, context.temp_allocator)
	node_panes_m(t.layout, &ids)
	for id in ids { pane_view_attach(c, id, c.estimate) }
}

////////////////////////////////
// Another computer: ssh host ardoise server --stdio

// A link over the standard input and output of `ssh -T host ardoise server --stdio` (the remote's own server, started
// there if none runs: its bridge does it). The identity is the SSH login: no password of ardoise's.
@(private = "file")
remote_connect :: proc(c: ^Conn, hello: ss.Hello, hooks: ss.Client_Hooks) -> (cl: ^ss.Client, why: string) {
	host := strings.trim_prefix(c.remote, "ssh://")
	host = strings.trim_suffix(host, "/")
	in_r, in_w, err1 := process.pipe()
	if err1 != nil { return nil, "no pipe" }
	out_r, out_w, err2 := process.pipe()
	if err2 != nil { os.close(in_r); os.close(in_w); return nil, "no pipe" }
	p, err := process.start({command = {"ssh", "-T", "-o", "BatchMode=yes", host, "ardoise", "server", "--stdio"}, stdin = in_r, stdout = out_w})
	os.close(in_r)
	os.close(out_w)
	if err != nil { os.close(in_w); os.close(out_r); return nil, "ssh did not start" }
	thread.run_with_poly_data(p, proc(p: os.Process) { _, _ = os.process_wait(p) })
	return ss.client_over(file_link(out_r, in_w), hello, hooks)
}

@(private = "file")
File_Link :: struct { using link: ss.Link, r, w: ^os.File }

@(private = "file")
file_link :: proc(r, w: ^os.File) -> ^ss.Link {
	l := new(File_Link, runtime.heap_allocator())
	l.r, l.w = r, w
	l.read = proc(l: ^ss.Link, buf: []u8) -> (int, bool) {
		f := (^File_Link)(l)
		n, err := os.read(f.r, buf)
		return n, err == nil && n > 0
	}
	l.write = proc(l: ^ss.Link, data: []u8) -> bool {
		f := (^File_Link)(l)
		_, err := os.write(f.w, data)
		return err == nil
	}
	l.close = proc(l: ^ss.Link) {
		f := (^File_Link)(l)
		os.close(f.w)
		f.w = nil
	}
	l.free = proc(l: ^ss.Link) {
		f := (^File_Link)(l)
		os.close(f.r)
		if f.w != nil { os.close(f.w) }
		free(f, runtime.heap_allocator())
	}
	return l
}
