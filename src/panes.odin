package ardoise

// A pane in the window: its screen (termview's source over gt:vt), its view, and its Rex data stream
// (rex.data.terminal.v1). Resizing from zoom or window resize updates pv.screen optimistically on the same frame
// (zero rewrap lag) and claims+resizes the Rex block in parallel.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"
import rex "rex"
import termview "termview"

Pane_Size :: struct {
	cols, rows, cell_w, cell_h: u16,
}

Pane_View :: struct {
	id:             u32,
	rex_id:         string,      // Rex block_id (owned)
	session_rex_id: string,      // Rex session_id (owned)
	conn:           ^Conn,
	screen:         termview.Screen,
	view:           termview.View,
	stream:         ^rex.Stream, // guarded by stream_lock
	stream_lock:    sync.Mutex,
	attached:       bool,
	owned:          bool,        // session.own_block sent
	gone:           bool,        // detached: freed once no reader holds it (holds = 0)
	holds:          int,         // (atomic) active stream/thread holds
	offset:         u64,         // (atomic) bytes fed so far
	loaded:         bool,        // (atomic) initial snapshot loaded
	size_cols, size_rows: int,   // (atomic) current grid size
	size_sent:      Pane_Size,   // last size requested from Rex
	revives:        int,         // streams reopened in a row, each less than REVIVE_WINDOW after the last (stream_lock)
	revived_at:     time.Tick,   // (stream_lock)
}

// A stream that keeps ending this fast, REVIVE_LIMIT times in a row, is left closed: its block refuses to stream.
@(private = "file") REVIVE_WINDOW :: 2 * time.Second
@(private = "file") REVIVE_LIMIT  :: 5

// (under the connection's lock) A pane's view, made and attached with `size` when it has none.
pane_view_attach :: proc(c: ^Conn, id: u32, block_rex_id, session_rex_id: string, size: Pane_Size) -> ^Pane_View {
	if pv := c.panes[id]; pv != nil { return pv }
	context.allocator = runtime.heap_allocator()
	pv := new(Pane_View)
	pv.id = id
	pv.rex_id = strings.clone(block_rex_id)
	pv.session_rex_id = strings.clone(session_rex_id)
	pv.conn = c
	cols := size.cols > 0 ? int(size.cols) : 80
	rows := size.rows > 0 ? int(size.rows) : 24
	pv.size_cols, pv.size_rows = cols, rows
	termview.screen_init(&pv.screen, cols, rows)
	pv.screen.user = pv
	pv.screen.on_write = proc(user: rawptr, bytes: string) {
		pv := (^Pane_View)(user)
		conn_input(pv.conn, pv.session_rex_id, pv.rex_id, bytes)
	}
	pv.screen.on_resize = proc(user: rawptr, cols, rows: int, cell: [2]int) {
		pv := (^Pane_View)(user)
		s := Pane_Size{cols = u16(cols), rows = u16(rows), cell_w = u16(cell.x), cell_h = u16(cell.y)}
		if s == pv.size_sent { return }
		pv.size_sent = s
		// Optimistic local rewrap on the exact same frame so zooming/resizing has zero visual lag.
		sync.atomic_store(&pv.size_cols, cols)
		sync.atomic_store(&pv.size_rows, rows)
		termview.screen_resize(&pv.screen, cols, rows, cell)
		if !pv.owned {
			pv.owned = true
			conn_call(pv.conn, "session.own_block", fmt.tprintf(`{{"session_id":%s,"block_ids":[%s],"mode":"take"}}`, json_quoted(pv.session_rex_id), json_quoted(pv.rex_id)))
		}
		conn_size(pv.conn, pv.session_rex_id, pv.rex_id, s)
	}
	termview.init(&pv.view, termview.screen_source(&pv.screen), cols, rows)
	pv.size_sent = size
	pv.attached = true
	c.panes[id] = pv

	// Consume pre-issued bootstrap ticket if available; otherwise request a fresh ticket via data.connect.
	ticket := ""
	if t, has := c.tickets[block_rex_id]; has {
		ticket = strings.clone(t)
		for k, val in c.tickets {
			if k == block_rex_id {
				delete_key(&c.tickets, k)
				delete(k)
				delete(val)
				break
			}
		}
	}
	pane_stream_start(c, pv, ticket)
	return pv
}

// Opens the Rex terminal data stream on a lightweight background thread (never blocks the UI thread).
pane_stream_start :: proc(c: ^Conn, pv: ^Pane_View, ticket_owned: string) {
	sync.atomic_add(&pv.holds, 1)
	if ticket_owned != "" {
		Start :: struct { c: ^Conn, pv: ^Pane_View, ticket: string }
		st := new(Start, runtime.heap_allocator())
		st^ = {c, pv, ticket_owned}
		thread.create_and_start_with_poly_data(st, proc(st: ^Start) {
			defer {
				delete(st.ticket, runtime.heap_allocator())
				pane_unhold(st.pv)
				free(st, runtime.heap_allocator())
			}
			pane_stream_open_with_ticket(st.c, st.pv, st.ticket)
		}, self_cleanup = true)
		return
	}
	// Request a fresh ticket from Rex control API
	payload := fmt.tprintf(
		`{{"session_id":%s,"block_id":%s,"data_ref_id":"terminal","subprotocol":"rex.data.terminal.v1"}}`,
		json_quoted(pv.session_rex_id), json_quoted(pv.rex_id),
	)
	conn_call(c, "data.connect", payload, proc(user: rawptr, res, err_code, _err_msg: string) {
		pv := (^Pane_View)(user)
		if err_code != "" || sync.atomic_load(&pv.gone) {
			pane_unhold(pv)
			return
		}
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { pane_unhold(pv); return }
		ticket := strings.clone(json_text(v, "ticket"), runtime.heap_allocator())
		if ticket == "" { pane_unhold(pv); return }
		Start :: struct { pv: ^Pane_View, ticket: string }
		st := new(Start, runtime.heap_allocator())
		st^ = {pv, ticket}
		thread.create_and_start_with_poly_data(st, proc(st: ^Start) {
			defer {
				delete(st.ticket, runtime.heap_allocator())
				pane_unhold(st.pv)
				free(st, runtime.heap_allocator())
			}
			pane_stream_open_with_ticket(st.pv.conn, st.pv, st.ticket)
		}, self_cleanup = true)
	}, pv)
}

@(private = "file")
pane_stream_open_with_ticket :: proc(c: ^Conn, pv: ^Pane_View, ticket: string) {
	if sync.atomic_load(&pv.gone) || sync.atomic_load(&c.stopping) { return }
	sync.atomic_add(&pv.holds, 1)   // held by the stream reader until closed()
	hooks := rex.Stream_Hooks{
		user = pv,
		snapshot = proc(user: rawptr, data: []u8, cols, rows, cw, ch: int) {
			pv := (^Pane_View)(user)
			if sync.atomic_load(&pv.gone) { return }
			loaded := false
			if len(data) > 0 {
				loaded = termview.screen_load(&pv.screen, data, native = true, cols = cols, rows = rows)
			}
			if !loaded {
				// Fallback if Ghostty snapshot version ever differs: seed from com.superlogical.terminal.format (VT)
				if ctrl := pv.conn.ctrl; ctrl != nil {
					if fres, ec, _ := rex.control_call_wait(ctrl, "com.superlogical.terminal.format",
						fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":{{"format":"vt"}}}}`, json_quoted(pv.session_rex_id), json_quoted(pv.rex_id)),
						allocator = context.temp_allocator); ec == "" {
						if fv, ferr := json.parse_string(fres, allocator = context.temp_allocator); ferr == nil {
							content := json_text(fv, "content")
							_ = termview.screen_load(&pv.screen, transmute([]u8)content, native = false, cols = cols, rows = rows)
						}
					}
				}
			}
			if cols > 0 && rows > 0 {
				sync.atomic_store(&pv.size_cols, cols)
				sync.atomic_store(&pv.size_rows, rows)
			}
			sync.atomic_store(&pv.loaded, true)
			trace_mark(.First_Bytes)
			conn_wake(pv.conn)
		},
		output = proc(user: rawptr, data: []u8) {
			pv := (^Pane_View)(user)
			if sync.atomic_load(&pv.gone) { return }
			termview.screen_feed(&pv.screen, data)
			sync.atomic_add(&pv.offset, u64(len(data)))
			trace_mark(.First_Bytes)
			conn_wake(pv.conn)
		},
		resize = proc(user: rawptr, cols, rows, cw, ch: int) {
			pv := (^Pane_View)(user)
			if sync.atomic_load(&pv.gone) || cols <= 0 || rows <= 0 { return }
			if sync.atomic_load(&pv.size_cols) != cols || sync.atomic_load(&pv.size_rows) != rows {
				termview.screen_resize(&pv.screen, cols, rows, {cw, ch})
				sync.atomic_store(&pv.size_cols, cols)
				sync.atomic_store(&pv.size_rows, rows)
				conn_wake(pv.conn)
			}
		},
		child_exited = proc(user: rawptr, exit_code: int) {
			pv := (^Pane_View)(user)
			if sync.atomic_load(&pv.gone) { return }
			sync.lock(&pv.conn.lock)
			append(&pv.conn.events, fmt.aprintf(`{{"event":"exit","pane":%d,"code":%d}}`, pv.id, exit_code, allocator = runtime.heap_allocator()))
			sync.unlock(&pv.conn.lock)
			conn_wake(pv.conn)
		},
		closed = proc(user: rawptr, ok: bool) {
			pv := (^Pane_View)(user)
			if !ok && sync.atomic_load(&pv.conn.state) == .Ready { pane_stream_revive(pv.conn, pv) }
			pane_unhold(pv)
		},
	}
	st, why := rex.stream_open(conn_endpoint(c), ticket, hooks)
	if st == nil {
		_ = why
		pane_unhold(pv)   // release the reader hold since stream never started
		return
	}
	sync.lock(&pv.stream_lock)
	if sync.atomic_load(&pv.gone) {
		sync.unlock(&pv.stream_lock)
		rex.stream_close(st)
		return
	}
	pv.stream = st
	sync.unlock(&pv.stream_lock)
}

// (any thread but the UI's, never under the connection's lock) Opens a new stream for a pane still shown whose stream
// ended without being asked, or whose stream belongs to a lost control connection: a pane never stays blank.
pane_stream_revive :: proc(c: ^Conn, pv: ^Pane_View) {
	if sync.atomic_load(&pv.gone) || sync.atomic_load(&c.stopping) { return }
	sync.lock(&pv.stream_lock)
	now := time.tick_now()
	pv.revives = pv.revived_at != {} && time.tick_diff(pv.revived_at, now) < REVIVE_WINDOW ? pv.revives + 1 : 0
	pv.revived_at = now
	give_up := pv.revives >= REVIVE_LIMIT
	old := pv.stream
	pv.stream = nil
	sync.unlock(&pv.stream_lock)
	if old != nil {
		thread.create_and_start_with_poly_data(old, proc(st: ^rex.Stream) { rex.stream_close(st) }, self_cleanup = true)
	}
	if give_up { return }
	sync.atomic_store(&pv.offset, 0)
	ticket := ""
	sync.lock(&c.lock)
	for k, val in c.tickets {
		if k == pv.rex_id {
			ticket = val
			delete_key(&c.tickets, k)
			delete(k, runtime.heap_allocator())
			break
		}
	}
	sync.unlock(&c.lock)
	pane_stream_start(c, pv, ticket)
}

// (under the connection's lock) The pane leaves the window: its stream is closed asynchronously and freed once holds == 0.
pane_view_detach :: proc(c: ^Conn, pv: ^Pane_View) {
	if sync.atomic_exchange(&pv.gone, true) { return }
	delete_key(&c.panes, pv.id)
	append(&c.graveyard, pv)
	// Close stream off the UI thread so thread.join inside rex.stream_close never blocks the frame!
	sync.lock(&pv.stream_lock)
	st := pv.stream
	pv.stream = nil
	sync.unlock(&pv.stream_lock)
	if st != nil {
		thread.create_and_start_with_poly_data(st, proc(st: ^rex.Stream) { rex.stream_close(st) }, self_cleanup = true)
	}
}

pane_unhold :: proc(pv: ^Pane_View) { sync.atomic_sub(&pv.holds, 1) }

pane_view_free :: proc(pv: ^Pane_View) {
	termview.destroy(&pv.view)
	termview.screen_destroy(&pv.screen)
	delete(pv.rex_id, runtime.heap_allocator())
	delete(pv.session_rex_id, runtime.heap_allocator())
	free(pv, runtime.heap_allocator())
}
