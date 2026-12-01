package ardoise

// The window's connection to the Rex server (src/rex). Its worker thread connects via rex.control_connect, runs
// session.bootstrap (fetching sessions, active session view, and initial data tickets in one round trip), creates a
// first session when the server is empty, and keeps the model fresh from Rex server events. All requests and terminal
// input go through an ordered sender thread so the interface thread never waits on I/O.

import "base:runtime"
import "core:encoding/json"
import "core:crypto"
import "core:encoding/hex"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import rex "rex"
import termview "termview"

Conn_State :: enum u8 { Connecting, Ready, Lost, Refused }

@(private = "file")
Out_Kind :: enum u8 { Request, Input, Size, Stop }

@(private = "file")
Out :: struct {
	kind:           Out_Kind,
	method:         string,
	session_rex_id: string,   // owned
	block_rex_id:   string,   // owned
	data:           string,   // owned: JSON payload (Request) or bytes (Input)
	size:           Pane_Size,
	done:           rex.Reply_Proc,
	user:           rawptr,
}

Conn :: struct {
	endpoints:     []string,              // where the host's server is, tried in order (owned; {""}: the local default)
	at:            int,                   // the endpoint that answered last (atomic)
	label:         string,                // the host's name, shown (owned)
	local:         bool,                  // this computer's server: started when missing, a first session made when empty
	hosts:         ^Hosts,                // the local connection reads the host list into it (hosts.odin)
	state:         Conn_State,            // (atomic)
	stopping:      bool,                  // (atomic)
	wake:          proc(user: rawptr),
	wake_user:     rawptr,
	wake_owed:     bool,                  // (atomic)

	ctrl:          ^rex.Control,
	worker:        ^thread.Thread,
	sender:        ^thread.Thread,
	out_lock:      sync.Mutex,
	out_cond:      sync.Cond,
	outbox:        [dynamic]Out,

	lock:          sync.Mutex,
	why:           string,                // last error/refusal (owned)
	model:         ^Model,                // latest parsed model (handed to interface via model_take)
	serial:        u64,
	events:        [dynamic]string,       // JSON events for the interface (exit, bell, ...)
	panes:         map[u32]^Pane_View,
	graveyard:     [dynamic]^Pane_View,
	estimate:      Pane_Size,

	// Rex state (guarded by lock)
	sessions:      [dynamic]Rex_Session_Entry,
	views:         map[string]string,     // session_id -> raw JSON view
	revisions:     map[string]i64,        // session_id -> highest applied revision
	attached_sids: map[string]bool,       // sessions attached on the current control connection
	tickets:       map[string]string,     // block_id -> unused bootstrap ticket
	asked_session: bool,
	reconnect_tok: string,                // latest control reconnect token

	// What is typed, per pane: Rex runs terminal.write calls at the same time, so two in flight can swap their text.
	// One write per pane is in flight; what comes meanwhile waits in its lane and goes as one write after the reply.
	lanes_lock:    sync.Mutex,
	lanes:         map[string]^Write_Lane, // block_id -> lane (owned)

	live:          map[string]^Pane_Live,  // block_id -> what its program says (pane_live.odin; guarded by lock)

	// Calls that make something (a session, a tab, a split) asked while the host was away or lost on the way: sent
	// again when it is back, with the same idempotency_key, so Rex makes each once (guarded by lock).
	retries:       [dynamic]^Retry,
}

Retry :: struct {
	conn:     ^Conn,
	method:   string,   // owned
	payload:  string,   // owned, with its idempotency_key
	done:     rex.Reply_Proc,
	user:     rawptr,
	attempts: int,
}

// How many times a call is sent before its failure is given to its caller.
RETRY_ATTEMPTS :: 5

@(private = "file")
Write_Lane :: struct {
	conn:           ^Conn,
	session_rex_id: string,   // owned
	block_rex_id:   string,   // owned
	in_flight:      bool,
	pending:        [dynamic]u8,
}

// A connection to a host's server. `endpoints`: where it is, tried in order (nil: the local default server).
conn_start :: proc(endpoints: []string, label := "", local := true) -> ^Conn {
	context.allocator = runtime.heap_allocator()
	c := new(Conn)
	c.endpoints = make([]string, max(len(endpoints), 1))
	for e, i in endpoints { c.endpoints[i] = strings.clone(e) }
	c.label = strings.clone(label)
	c.local = local
	c.panes = make(map[u32]^Pane_View)
	c.views = make(map[string]string)
	c.revisions = make(map[string]i64)
	c.attached_sids = make(map[string]bool)
	c.tickets = make(map[string]string)
	c.lanes = make(map[string]^Write_Lane)
	c.live = make(map[string]^Pane_Live)
	c.retries = make([dynamic]^Retry)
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
	if ctrl := c.ctrl; ctrl != nil { rex.ws_close(ctrl.ws) }
	thread.join(c.worker)
	thread.destroy(c.worker)
	if c.ctrl != nil { rex.control_destroy(c.ctrl); c.ctrl = nil }

	context.allocator = runtime.heap_allocator()
	// Close every remaining pane stream before freeing Pane_Views
	sync.lock(&c.lock)
	for _, pv in c.panes {
		sync.atomic_store(&pv.gone, true)
		sync.lock(&pv.stream_lock)
		st := pv.stream
		pv.stream = nil
		sync.unlock(&pv.stream_lock)
		if st != nil { rex.stream_close(st) }
		append(&c.graveyard, pv)
	}
	clear(&c.panes)
	sync.unlock(&c.lock)
	// Wait briefly for detached stream threads to drop holds
	began := time.tick_now()
	for len(c.graveyard) > 0 && time.tick_since(began) < 2 * time.Second {
		for i := len(c.graveyard) - 1; i >= 0; i -= 1 {
			if sync.atomic_load(&c.graveyard[i].holds) == 0 {
				pane_view_free(c.graveyard[i])
				unordered_remove(&c.graveyard, i)
			}
		}
		if len(c.graveyard) > 0 { time.sleep(2 * time.Millisecond) }
	}
	for pv in c.graveyard { pane_view_free(pv) }
	delete(c.graveyard)
	delete(c.panes)
	model_free(c.model)
	for e in c.events { delete(e) }
	delete(c.events)
	for o in c.outbox { out_free(o) }
	delete(c.outbox)
	for s in c.sessions { delete(s.rex_id); delete(s.label) }
	delete(c.sessions)
	for k, v in c.views { delete(k); delete(v) }
	delete(c.views)
	for k in c.revisions { delete(k) }
	delete(c.revisions)
	for k in c.attached_sids { delete(k) }
	delete(c.attached_sids)
	for k, v in c.tickets { delete(k); delete(v) }
	delete(c.tickets)
	for _, l in c.lanes { delete(l.session_rex_id); delete(l.block_rex_id); delete(l.pending); free(l) }
	delete(c.lanes)
	pane_live_free(c)
	for r in c.retries { retry_free(r) }
	delete(c.retries)
	delete(c.why)
	for e in c.endpoints { delete(e) }
	delete(c.endpoints)
	delete(c.label)
	delete(c.reconnect_tok)
	free(c)
}

@(private = "file")
out_free :: proc(o: Out) {
	heap := runtime.heap_allocator()
	delete(o.session_rex_id, heap)
	delete(o.block_rex_id, heap)
	delete(o.data, heap)
}

// Why the connection is not ready ("": `otherwise`), for a tip. Read under its lock.
conn_why :: proc(c: ^Conn, otherwise: string) -> string {
	if c == nil { return otherwise }
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	return c.why != "" ? fmt.tprintf("%s: %s", otherwise, c.why) : otherwise
}

// The actions this window performs for other clients (client.perform), declared after each connection.
CLIENT_URL_OPEN     :: "client.url.open"
CLIENT_ACTIONS_JSON :: `{"server_actions":"none","actions":[{"name":"client.url.open","kind":"client","title":"Open URL","description":"Opens a URL with the app this computer uses for it, such as the browser.","args":{"type":"object","properties":{"url":{"type":"string"}},"required":["url"]}}]}`

// The endpoint that answered (a stream opens on the same server).
conn_endpoint :: proc(c: ^Conn) -> string { return c.endpoints[sync.atomic_load(&c.at)] }

conn_wake :: proc(c: ^Conn) {
	if c.wake == nil || sync.atomic_exchange(&c.wake_owed, true) { return }
	c.wake(c.wake_user)
}

conn_out :: proc(c: ^Conn, o: Out) {
	sync.lock(&c.out_lock)
	append(&c.outbox, o)
	sync.cond_signal(&c.out_cond)
	sync.unlock(&c.out_lock)
}

conn_call :: proc(c: ^Conn, method: string, params := "", done: rex.Reply_Proc = nil, user: rawptr = nil) {
	if c == nil { return }
	conn_out(c, {kind = .Request, method = method, data = strings.clone(params, runtime.heap_allocator()), done = done, user = user})
}

conn_input :: proc(c: ^Conn, session_rex_id, block_rex_id, bytes: string) {
	if c == nil || session_rex_id == "" || block_rex_id == "" || bytes == "" { return }
	heap := runtime.heap_allocator()
	conn_out(c, {
		kind           = .Input,
		session_rex_id = strings.clone(session_rex_id, heap),
		block_rex_id   = strings.clone(block_rex_id, heap),
		data           = strings.clone(bytes, heap),
	})
}

conn_size :: proc(c: ^Conn, session_rex_id, block_rex_id: string, size: Pane_Size) {
	if c == nil || session_rex_id == "" || block_rex_id == "" { return }
	heap := runtime.heap_allocator()
	conn_out(c, {
		kind           = .Size,
		session_rex_id = strings.clone(session_rex_id, heap),
		block_rex_id   = strings.clone(block_rex_id, heap),
		size           = size,
	})
}

@(private = "file")
conn_send :: proc(c: ^Conn) {
	context.allocator = runtime.heap_allocator()
	batch := make([dynamic]Out)
	defer delete(batch)
	for {
		sync.lock(&c.out_lock)
		for len(c.outbox) == 0 { sync.cond_wait(&c.out_cond, &c.out_lock) }
		clear(&batch)
		append(&batch, ..c.outbox[:])
		clear(&c.outbox)
		sync.unlock(&c.out_lock)
		for o in batch {
			if o.kind == .Stop { out_free(o); return }
			ctrl := c.ctrl
			if ctrl == nil || sync.atomic_load(&c.state) != .Ready {
				if o.done != nil { o.done(o.user, "", "offline", "not connected") }
				out_free(o)
				continue
			}
			switch o.kind {
			case .Stop:
			case .Request:
				rex.control_call(ctrl, o.method, o.data, o.done, o.user)
			case .Input:
				lane_write(c, o.session_rex_id, o.block_rex_id, o.data)
			case .Size:
				payload: string
				if o.size.cell_w > 0 && o.size.cell_h > 0 {
					payload = fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":{{"columns":%d,"rows":%d,"cell_width_px":%d,"cell_height_px":%d}}}}`,
						rex.json_quote(o.session_rex_id), rex.json_quote(o.block_rex_id), o.size.cols, o.size.rows, o.size.cell_w, o.size.cell_h)
				} else {
					payload = fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":{{"columns":%d,"rows":%d}}}}`,
						rex.json_quote(o.session_rex_id), rex.json_quote(o.block_rex_id), o.size.cols, o.size.rows)
				}
				rex.control_call(ctrl, "com.superlogical.terminal.resize", payload)
			}
			out_free(o)
		}
		free_all(context.temp_allocator)
	}
}

// A call that makes something, safe to send again: its payload (a JSON object) gets an idempotency_key, and a failure
// of the connection (offline, closed, timeout) keeps it for the next connection instead of losing it.
conn_call_safe :: proc(c: ^Conn, method, payload: string, done: rex.Reply_Proc = nil, user: rawptr = nil) {
	if c == nil { return }
	heap := runtime.heap_allocator()
	key: [16]u8
	crypto.rand_bytes(key[:])
	body := strings.trim_left_space(payload)
	if !strings.has_prefix(body, "{") { return }
	sep := strings.trim_space(body[1:]) == "}" ? "" : ","
	r := new(Retry, heap)
	r^ = {conn = c, method = strings.clone(method, heap), done = done, user = user}
	r.payload = fmt.aprintf(`{{"idempotency_key":"%s"%s%s`, hex.encode(key[:], context.temp_allocator), sep, body[1:], allocator = heap)
	retry_send(r)
}

// How many calls wait for the host (a test reads it).
conn_retries_pending :: proc(c: ^Conn) -> int {
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	return len(c.retries)
}

@(private = "file")
retry_send :: proc(r: ^Retry) {
	r.attempts += 1
	conn_call(r.conn, r.method, r.payload, proc(user: rawptr, res, ec, em: string) {
		r := (^Retry)(user)
		c := r.conn
		// (the reader may hold the control's lock on this path: no call from here, only the list)
		lost := ec == "offline" || ec == "closed" || ec == "timeout"
		if lost && r.attempts < RETRY_ATTEMPTS && !sync.atomic_load(&c.stopping) {
			sync.lock(&c.lock)
			append(&c.retries, r)
			sync.unlock(&c.lock)
			return
		}
		if r.done != nil { r.done(r.user, res, ec, em) }
		retry_free(r)
	}, r)
}

// The connection is back: every kept call goes again, with its key.
@(private = "file")
retries_send :: proc(c: ^Conn) {
	sync.lock(&c.lock)
	kept := slice.clone(c.retries[:], context.temp_allocator)
	clear(&c.retries)
	sync.unlock(&c.lock)
	for r in kept { retry_send(r) }
}

@(private = "file")
retry_free :: proc(r: ^Retry) {
	heap := runtime.heap_allocator()
	delete(r.method, heap)
	delete(r.payload, heap)
	free(r, heap)
}

// Adds typed bytes to the pane's lane, and sends them now when no write of that pane is in flight.
@(private = "file")
lane_write :: proc(c: ^Conn, session_rex_id, block_rex_id, data: string) {
	heap := runtime.heap_allocator()
	sync.lock(&c.lanes_lock)
	l := c.lanes[block_rex_id]
	if l == nil {
		l = new(Write_Lane, heap)
		l.conn = c
		l.session_rex_id = strings.clone(session_rex_id, heap)
		l.block_rex_id = strings.clone(block_rex_id, heap)
		l.pending = make([dynamic]u8, heap)
		c.lanes[l.block_rex_id] = l
	}
	append(&l.pending, data)
	send := !l.in_flight
	defer pane_live_typed(c, block_rex_id)
	if send { l.in_flight = true }
	sync.unlock(&c.lanes_lock)
	if send { lane_send(l) }
}

// Sends what waits in the lane as one write. Its reply sends what came meanwhile; a failure (the connection gone)
// drops it, as everything typed while the server is away.
@(private = "file")
lane_send :: proc(l: ^Write_Lane) {
	c := l.conn
	sync.lock(&c.lanes_lock)
	if len(l.pending) == 0 || c.ctrl == nil {
		clear(&l.pending)
		l.in_flight = false
		sync.unlock(&c.lanes_lock)
		return
	}
	payload := fmt.aprintf(`{{"session_id":%s,"block_id":%s,"args":{{"data":%s}}}}`,
		rex.json_quote(l.session_rex_id), rex.json_quote(l.block_rex_id), rex.json_quote(string(l.pending[:])), allocator = runtime.heap_allocator())
	clear(&l.pending)
	ctrl := c.ctrl
	sync.unlock(&c.lanes_lock)
	defer delete(payload, runtime.heap_allocator())
	rex.control_call(ctrl, "com.superlogical.terminal.write", payload, proc(user: rawptr, _res, ec, _em: string) {
		l := (^Write_Lane)(user)
		c := l.conn
		if ec != "" {
			// (the reader may hold the control's lock here: no call from this path)
			sync.lock(&c.lanes_lock)
			clear(&l.pending)
			l.in_flight = false
			sync.unlock(&c.lanes_lock)
			return
		}
		lane_send(l)
	}, l)
}

@(private = "file")
conn_run :: proc(c: ^Conn) {
	context.allocator = runtime.heap_allocator()
	tries := 0
	for !sync.atomic_load(&c.stopping) {
		// (each endpoint in turn, from the first: the list's order is the person's preference)
		ctrl: ^rex.Control
		why: string
		for ep, i in c.endpoints {
			ctrl, why = rex.control_connect(ep, APP_TITLE, APP_VERSION, conn_hooks(c), c.reconnect_tok, autostart = c.local && i == 0)
			if ctrl != nil { sync.atomic_store(&c.at, i); break }
			if sync.atomic_load(&c.stopping) { return }
		}
		if ctrl == nil {
			sync.lock(&c.lock)
			delete(c.why)
			c.why = strings.clone(why)
			sync.unlock(&c.lock)
			tries += 1
			sync.atomic_store(&c.state, tries == 1 ? .Connecting : .Lost)
			conn_wake(c)
			for wait := min(50 << uint(min(tries, 6)), 3000); wait > 0 && !sync.atomic_load(&c.stopping); wait -= 10 { time.sleep(10 * time.Millisecond) }
			continue
		}
		trace_mark(.Server_Up)
		tries = 0
		if ctrl.reconnect_token != "" {
			delete(c.reconnect_tok)
			c.reconnect_tok = strings.clone(ctrl.reconnect_token)
		}
		c.ctrl = ctrl
		sync.atomic_store(&c.state, .Ready)
		conn_bootstrap(c, ctrl)
		retries_send(c)
		conn_call(c, "client.keymap", CLIENT_ACTIONS_JSON)
		if c.hosts != nil { hosts_refresh(c) }
		conn_wake(c)
		for sync.atomic_load(&c.state) == .Ready && !sync.atomic_load(&c.stopping) { time.sleep(20 * time.Millisecond) }
		if sync.atomic_load(&c.stopping) { return }
		c.ctrl = nil
		rex.control_destroy(ctrl)
		free_all(context.temp_allocator)
	}
}

@(private = "file")
conn_bootstrap :: proc(c: ^Conn, ctrl: ^rex.Control) {
	req := `{"event_scope":"session","data_tickets":[{"creator_name":"com.superlogical.terminal","data_ref_id":"terminal","subprotocol":"rex.data.terminal.v1"}]}`
	res, ec, _ := rex.control_call_wait(ctrl, "session.bootstrap", req, allocator = context.temp_allocator)
	if ec != "" { return }
	v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }

	heap := runtime.heap_allocator()
	sync.lock(&c.lock)
	// Reset connection-scoped attachment state
	for k in c.attached_sids { delete(k, heap) }
	clear(&c.attached_sids)
	for k, val in c.tickets { delete(k, heap); delete(val, heap) }
	clear(&c.tickets)

	// 1. Pre-issued data tickets for every visible terminal block
	if dt, ok := json_field(v, "data_tickets").(json.Array); ok {
		for item in dt {
			bid := json_text(item, "block_id")
			tok := json_text(item, "ticket")
			if bid != "" && tok != "" { c.tickets[strings.clone(bid, heap)] = strings.clone(tok, heap) }
		}
	}

	// 2. Full session list from attach_all
	conn_sessions_replace_locked(c, json_field(json_field(v, "attach_all"), "sessions"))

	// 3. Selected session view (already attached by bootstrap)
	has_selected := false
	if sel := json_field(v, "selected_session"); sel != nil {
		if view_v := json_field(sel, "view"); view_v != nil {
			sid := json_text(view_v, "session_id")
			rev := json_int(view_v, "revision")
			if sid != "" {
				has_selected = true
				c.attached_sids[strings.clone(sid, heap)] = true
				if raw_view := extract_view_json(res); raw_view != "" {
					conn_view_set_locked(c, sid, rev, raw_view)
				}
			}
		}
	}
	empty := len(c.sessions) == 0
	ask := empty && !c.asked_session && c.local
	if ask { c.asked_session = true }
	conn_rebuild_model_locked(c)
	kept := make([dynamic]^Pane_View, 0, len(c.panes), context.temp_allocator)
	for _, pv in c.panes { append(&kept, pv) }
	sync.unlock(&c.lock)

	// The panes shown before the control connection was lost read streams of that connection: open them again.
	for pv in kept { pane_stream_revive(c, pv) }

	if ask {
		rex.control_call(ctrl, "session.create", `{"initial_windows":[{"layout":{"block":{"flavor":"com.superlogical.terminal.shell"}}}]}`, proc(user: rawptr, res, ec, _em: string) {
			if ec != "" { return }
			c := (^Conn)(user)
			v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
			if err != nil { return }
			if sid := json_text(v, "session_id"); sid != "" { conn_attach_session(c, sid) }
		}, c)
	} else if !has_selected && len(c.sessions) > 0 {
		sync.lock(&c.lock)
		first := strings.clone(c.sessions[0].rex_id, context.temp_allocator)
		sync.unlock(&c.lock)
		conn_attach_session(c, first)
	}
	conn_wake(c)
}

// Attaches to `sid` (if not yet attached) and fetches its view.
conn_attach_session :: proc(c: ^Conn, sid: string) {
	if c == nil || sid == "" { return }
	payload := fmt.tprintf(`{{"session_id":%s}}`, json_quoted(sid))
	conn_call(c, "session.attach", payload, proc(user: rawptr, res, ec, _em: string) {
		if ec != "" { return }
		c := (^Conn)(user)
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		view_v := json_field(v, "view")
		if view_v == nil { return }
		sid := json_text(view_v, "session_id")
		rev := json_int(view_v, "revision")
		raw_view := extract_view_json(res)
		if sid == "" || raw_view == "" { return }
		sync.lock(&c.lock)
		if sid not_in c.attached_sids { c.attached_sids[strings.clone(sid, runtime.heap_allocator())] = true }
		conn_view_set_locked(c, sid, rev, raw_view)
		conn_rebuild_model_locked(c)
		sync.unlock(&c.lock)
		conn_wake(c)
	}, c)
}

@(private = "file")
conn_fetch_view :: proc(c: ^Conn, sid: string) {
	if sid == "" { return }
	payload := fmt.tprintf(`{{"session_id":%s}}`, json_quoted(sid))
	conn_call(c, "session.view", payload, proc(user: rawptr, res, ec, _em: string) {
		if ec != "" { return }
		c := (^Conn)(user)
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		sid := json_text(v, "session_id")
		rev := json_int(v, "revision")
		if sid == "" { return }
		sync.lock(&c.lock)
		conn_view_set_locked(c, sid, rev, res)
		conn_rebuild_model_locked(c)
		sync.unlock(&c.lock)
		conn_wake(c)
	}, c)
}

@(private = "file")
conn_refresh_sessions :: proc(c: ^Conn) {
	conn_call(c, "session.list", "", proc(user: rawptr, res, ec, _em: string) {
		if ec != "" { return }
		c := (^Conn)(user)
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		sync.lock(&c.lock)
		conn_sessions_replace_locked(c, json_field(v, "sessions"))
		conn_rebuild_model_locked(c)
		sync.unlock(&c.lock)
		conn_wake(c)
	}, c)
}

@(private = "file")
conn_hooks :: proc(c: ^Conn) -> rex.Control_Hooks {
	return {
		user = c,
		event = proc(user: rawptr, name: string, sid: string, pl: json.Value) {
			c := (^Conn)(user)
			switch name {
			case "session_view_changed":
				rev := json_int(pl, "revision")
				need := false
				sync.lock(&c.lock)
				if cur, has := c.revisions[sid]; !has || rev > cur { need = true }
				sync.unlock(&c.lock)
				if need && sid != "" { conn_fetch_view(c, sid) }
			case "session_created", "session_destroyed", "session_moved":
				conn_refresh_sessions(c)
			case "session_label_changed":
				conn_refresh_sessions(c)
				if sid != "" { conn_fetch_view(c, sid) }
			case "block_event":
				pane_live_event(c, pl)
			case "client_perform_requested":
				// (an action asked of this window, such as rex open's client.url.open: the interface does it and replies)
				sync.lock(&c.lock)
				append(&c.events, fmt.aprintf(`{{"event":"perform","call_id":%s,"action":%s,"url":%s}}`,
					json_quoted(json_text(pl, "call_id")), json_quoted(json_text(pl, "action")), json_quoted(json_text(json_field(pl, "args"), "url")), allocator = runtime.heap_allocator()))
				sync.unlock(&c.lock)
				conn_wake(c)
			case "hosts_changed":
				if c.hosts != nil && hosts_hash_differs(c.hosts, json_text(pl, "hash")) { hosts_refresh(c) }
			}
		},
		lost = proc(user: rawptr) {
			c := (^Conn)(user)
			sync.atomic_store(&c.state, .Lost)
			conn_wake(c)
		},
	}
}

@(private = "file")
conn_sessions_replace_locked :: proc(c: ^Conn, arr_val: json.Value) {
	heap := runtime.heap_allocator()
	for s in c.sessions { delete(s.rex_id, heap); delete(s.label, heap) }
	clear(&c.sessions)
	arr, ok := arr_val.(json.Array)
	if !ok { return }
	for sv in arr {
		sid := json_text(sv, "session_id")
		lbl := json_text(sv, "label")
		if sid != "" { append(&c.sessions, Rex_Session_Entry{strings.clone(sid, heap), strings.clone(lbl, heap)}) }
	}
}

@(private = "file")
conn_view_set_locked :: proc(c: ^Conn, sid: string, rev: i64, raw_view: string) {
	heap := runtime.heap_allocator()
	if cur, has := c.revisions[sid]; has && rev < cur { return }
	if prev, has := c.views[sid]; has {
		delete(prev, heap)
		c.views[sid] = strings.clone(raw_view, heap)
	} else {
		c.views[strings.clone(sid, heap)] = strings.clone(raw_view, heap)
	}
	if sid in c.revisions {
		c.revisions[sid] = rev
	} else {
		c.revisions[strings.clone(sid, heap)] = rev
	}
}

conn_rebuild_model_locked :: proc(c: ^Conn) {
	m := model_from_rex(c.sessions[:], c.views, c.live, c.label)
	if m == nil { return }
	c.serial += 1
	m.serial = c.serial
	old := c.model
	c.model = m
	model_free(old)
}

// Extracts the "view":{...} JSON object from a session.bootstrap or session.attach response.
@(private = "file")
extract_view_json :: proc(raw: string) -> string {
	needle := `"view":`
	idx := strings.index(raw, needle)
	if idx < 0 { return "" }
	i := idx + len(needle)
	for i < len(raw) && (raw[i] == ' ' || raw[i] == '\t' || raw[i] == '\n' || raw[i] == '\r') { i += 1 }
	if i >= len(raw) || raw[i] != '{' { return "" }
	start := i
	d, in_str, esc := 0, false, false
	for j := start; j < len(raw); j += 1 {
		ch := raw[j]
		if in_str {
			if esc { esc = false } else if ch == '\\' { esc = true } else if ch == '"' { in_str = false }
			continue
		}
		if ch == '"' { in_str = true } else if ch == '{' { d += 1 } else if ch == '}' {
			d -= 1
			if d == 0 { return raw[start : j + 1] }
		}
	}
	return ""
}

// The interface's side: each host's newer model; for the host shown, attaches the panes of the tab shown, detaches
// the ones that went. Every host's events.
model_take :: proc(app: ^App) {
	if app.hosts == nil { return }
	hosts_follow(app)
	for h in hosts_shown(app.hosts) { host_take(app, h) }
}

@(private = "file")
host_take :: proc(app: ^App, h: ^Host) {
	c := h.conn
	if c == nil { return }
	sync.atomic_store(&c.wake_owed, false)
	sync.lock(&c.lock)
	if c.model != nil && c.model.serial != h.model_serial {
		old := h.model
		h.model = c.model
		c.model = nil
		h.model_serial = h.model.serial
		sync.unlock(&c.lock)
		model_free(old)
		sync.lock(&c.lock)
	}
	if h == app.host && h.model_serial != app.model_serial {
		app.model = h.model
		app.model_serial = h.model_serial
		sync.unlock(&c.lock)
		model_reconcile(app)
		sync.lock(&c.lock)
	}
	events: []string
	if len(c.events) > 0 {
		events = make([]string, len(c.events), context.temp_allocator)
		copy(events, c.events[:])
		clear(&c.events)
	}
	// Reap detached panes whose stream threads have finished
	for i := len(c.graveyard) - 1; i >= 0; i -= 1 {
		if sync.atomic_load(&c.graveyard[i].holds) == 0 {
			pane_view_free(c.graveyard[i])
			unordered_remove(&c.graveyard, i)
		}
	}
	sync.unlock(&c.lock)
	for e in events {
		event_take(app, e, c)
		delete(e, runtime.heap_allocator())
	}
}

@(private = "file")
model_reconcile :: proc(app: ^App) {
	m := app.model
	if m == nil { return }
	s := model_session(m, app.session)
	if s == nil {
		// Prefer a session that already has tabs loaded (the bootstrapped/attached one), else the first session.
		for &cand in m.sessions {
			if len(cand.tabs) > 0 { s = &cand; break }
		}
		if s == nil && len(m.sessions) > 0 { s = &m.sessions[0] }
		app.session = s != nil ? s.id : 0
		app.focus = 0
	}
	if s != nil && len(s.tabs) == 0 {
		// Selected session is not yet attached: attach it now.
		need_attach := false
		sync.lock(&app.conn.lock)
		need_attach = s.rex_id not_in app.conn.attached_sids
		sync.unlock(&app.conn.lock)
		if need_attach { conn_attach_session(app.conn, s.rex_id) }
	}
	t := shown_tab(app)
	wanted := make(map[u32]bool, 8, context.temp_allocator)
	if t != nil {
		ids := make([dynamic]u32, context.temp_allocator)
		node_panes_m(t.layout, &ids)
		sync.lock(&app.conn.lock)
		for id in ids {
			wanted[id] = true
			if p := tab_pane(t, id); p != nil {
				sz := Pane_Size{cols = u16(max(p.cols, 2)), rows = u16(max(p.rows, 2))}
				pv := pane_view_attach(app.conn, id, p.rex_id, p.session_id, sz)
				termview.screen_colors(&pv.screen, app.colors.background, app.colors.foreground, app.colors.cursor, &app.colors.palette)
			}
		}
		// Keep panes of the shown session attached so tab switches are instant; detach panes that no longer exist.
		live := make(map[u32]bool, 16, context.temp_allocator)
		if s != nil {
			for &tab in s.tabs {
				for &p in tab.panes { live[p.id] = true }
			}
		}
		stale := make([dynamic]^Pane_View, context.temp_allocator)
		for id, pv in app.conn.panes { if !live[id] { append(&stale, pv) } }
		for pv in stale { pane_view_detach(app.conn, pv) }
		sync.unlock(&app.conn.lock)
		// (every tab's label and icon says what its panes run: each pane of the session is asked once)
		if s != nil {
			for &tab in s.tabs { for &p in tab.panes { pane_live_probe(app.conn, p.session_id, p.rex_id) } }
		}
		if !wanted[app.focus] { app.focus = wanted[t.active] ? t.active : (len(ids) > 0 ? ids[0] : 0) }
	}
}
