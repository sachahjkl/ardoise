package shellserver

// A client on the server's side: its reader answers its frames; its writer drains its queue to the link. Nothing that
// fills the queue waits for the link: a client that reads slowly falls behind, and past QUEUE_MOST a pane's output is
// dropped for it and a snapshot is owed instead (resync), which the writer sends once the queue has room.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:os"
import pty "../pty"
import vt "../vt"

client_start :: proc(s: ^Server, l: ^Link) {
	context.allocator = runtime.heap_allocator()
	c := new(Client_Conn)
	c.server, c.link = s, l
	c.queue = make([dynamic][]u8)
	sync.lock(&s.lock)
	append(&s.clients, c)
	sync.unlock(&s.lock)
	c.writer = thread.create_and_start_with_poly_data(c, client_write)
	c.reader = thread.create_and_start_with_poly_data(c, client_read, self_cleanup = true)
}

// The link closed; the reader and the writer end, and the client goes.
client_close :: proc(c: ^Client_Conn) {
	sync.lock(&c.qlock)
	already := c.closed
	c.closed = true
	sync.cond_broadcast(&c.qcond)
	sync.unlock(&c.qlock)
	if !already { c.link.close(c.link) }
}

// (the reader's end: the client out of every pane and of the server, then freed once the writer has ended)
@(private = "file")
client_gone :: proc(c: ^Client_Conn) {
	s := c.server
	client_close(c)
	thread.join(c.writer)
	thread.destroy(c.writer)
	sync.lock(&s.lock)
	for _, p in s.panes {
		sync.lock(&p.lock)
		for i := len(p.attached) - 1; i >= 0; i -= 1 {
			if p.attached[i].client == c { unordered_remove(&p.attached, i); pane_fit(p) }
		}
		for i := len(p.waiters) - 1; i >= 0; i -= 1 { if p.waiters[i].client == c { unordered_remove(&p.waiters, i) } }
		sync.unlock(&p.lock)
	}
	for x, i in s.clients { if x == c { ordered_remove(&s.clients, i); break } }
	sync.unlock(&s.lock)
	for f in c.queue { delete(f) }
	delete(c.queue)
	delete(c.resync)
	delete(c.name)
	link_destroy(c.link)
	free(c)
}

@(private = "file")
client_read :: proc(c: ^Client_Conn) {
	context.allocator = runtime.heap_allocator()
	defer client_gone(c)
	for {
		kind, payload, ok := frame_read(c.link)
		if !ok { return }
		switch kind {
		case .Hello:
			if !hello_answer(c, payload) { return }
		case .Request:
			handle_request(c, payload)
		case .Input:
			pane, data, has := pane_of(payload)
			if !has { continue }
			if p := pane_get(c.server, pane); p != nil {
				// (what is typed goes to the program at once, not behind what waits in its output: Ctrl+C under a flood)
				if !p.exited { pty_send(p, string(data)) }
				pane_release(p)
			}
		case .Size:
			pane, rest, has := pane_of(payload)
			if !has { continue }
			size, sized := size_read(rest)
			if !sized { continue }
			client_size(c, pane, size)
		case .Reply, .Event, .Output, .Snapshot:
		}
		free_all(context.temp_allocator)
	}
}

// A pane by its id, held: it is not freed until pane_release, whatever its reader does meanwhile. nil: none.
pane_get :: proc(s: ^Server, id: u32) -> ^Pane {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	p := s.panes[id]
	if p != nil { sync.atomic_add(&p.refs, 1) }
	return p
}

pane_release :: proc(p: ^Pane) {
	if sync.atomic_sub(&p.refs, 1) == 1 { pane_free(p) }
}

// A client's grid on a pane: the pane takes the smallest of its clients'.
@(private = "file")
client_size :: proc(c: ^Client_Conn, id: u32, size: Size) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	p := s.panes[id]
	if p == nil { return }
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	for &a in p.attached { if a.client == c { a.size = size } }
	pane_fit(p)
}

@(private = "file")
hello_answer :: proc(c: ^Client_Conn, payload: []u8) -> bool {
	s := c.server
	v, err := json.parse(payload, allocator = context.temp_allocator)
	if err != nil { return false }
	protocol := field_int(v, "protocol")
	c.name = strings.clone(field_text(v, "client"))
	c.snapshots = field_text(v, "vt") == s.opts.vt_commit
	answer := fmt.tprintf(`{{"protocol":%d,"program":%s,"version":%s,"vt":%s,"pid":%d}}`, PROTOCOL_VERSION,
		json_quote(s.opts.program), json_quote(s.opts.version), json_quote(s.opts.vt_commit), os.get_pid())
	enqueue(c, .Hello, transmute([]u8)answer)
	return protocol == PROTOCOL_VERSION
}

////////////////////////////////
// The queue

// A whole frame into the client's queue (the writer sends it).
enqueue :: proc(c: ^Client_Conn, kind: Frame_Kind, parts: ..[]u8) -> bool {
	total := 1
	for p in parts { total += len(p) }
	frame := make([]u8, 4 + total, runtime.heap_allocator())
	put_u32(frame[:4], u32(total))
	frame[4] = u8(kind)
	at := 5
	for p in parts { at += copy(frame[at:], p) }
	sync.lock(&c.qlock)
	defer sync.unlock(&c.qlock)
	if c.closed { delete(frame, runtime.heap_allocator()); return false }
	append(&c.queue, frame)
	c.queued += len(frame)
	sync.cond_signal(&c.qcond)
	return true
}

// A pane's bytes for a client: dropped past QUEUE_MOST, and a snapshot owed (under the pane's lock).
enqueue_output :: proc(c: ^Client_Conn, pane: u32, offset: u64, data: []u8) {
	sync.lock(&c.qlock)
	behind := c.queued > QUEUE_MOST
	owed := false
	for r in c.resync { if r == pane { owed = true } }
	if behind && !owed { append(&c.resync, pane) }
	sync.unlock(&c.qlock)
	if behind || owed { return }
	head: [12]u8
	put_u32(head[0:4], pane)
	put_u64(head[4:12], offset)
	enqueue(c, .Output, head[:], data)
}

enqueue_event :: proc(c: ^Client_Conn, event: string) { enqueue(c, .Event, transmute([]u8)event) }

enqueue_size :: proc(c: ^Client_Conn, pane: u32, s: Size) {
	b: [12]u8
	put_u32(b[0:4], pane)
	put_u16(b[4:6], s.cols); put_u16(b[6:8], s.rows); put_u16(b[8:10], s.cell_w); put_u16(b[10:12], s.cell_h)
	enqueue(c, .Size, b[:])
}

// A pane's state for a client that attaches or fell behind: its snapshot at its offset (or, for a client of another
// libghostty-vt, its screen as VT text), then its size. Under the pane's lock: what follows is in order.
enqueue_snapshot :: proc(c: ^Client_Conn, p: ^Pane) {
	data: []u8
	if c.snapshots {
		data = snapshot_of(p, context.temp_allocator)
	} else {
		data = transmute([]u8)capture_text(p, vt.FORMATTER_FORMAT_VT, context.temp_allocator)
	}
	head: [16]u8
	put_u32(head[0:4], p.id)
	put_u64(head[4:12], p.offset)
	put_u16(head[12:14], p.size.cols)
	put_u16(head[14:16], p.size.rows)
	flag := [1]u8{c.snapshots ? 1 : 0}
	enqueue(c, .Snapshot, head[:], flag[:], data)
}

reply :: proc(c: ^Client_Conn, id: i64, result: string) {
	enqueue_event_kind(c, .Reply, fmt.tprintf(`{{"id":%d,"result":%s}}`, id, result))
}

reply_error :: proc(c: ^Client_Conn, id: i64, why: string) {
	enqueue_event_kind(c, .Reply, fmt.tprintf(`{{"id":%d,"error":%s}}`, id, json_quote(why)))
}

@(private = "file")
enqueue_event_kind :: proc(c: ^Client_Conn, kind: Frame_Kind, text: string) { enqueue(c, kind, transmute([]u8)text) }

// The writer: the queue to the link, frames gathered into large writes; then the snapshots owed.
@(private = "file")
client_write :: proc(c: ^Client_Conn) {
	context.allocator = runtime.heap_allocator()
	batch := make([dynamic][]u8)
	defer delete(batch)
	gather := make([dynamic]u8)
	defer delete(gather)
	for {
		sync.lock(&c.qlock)
		for len(c.queue) == 0 && len(c.resync) == 0 && !c.closed { sync.cond_wait(&c.qcond, &c.qlock) }
		if c.closed { sync.unlock(&c.qlock); return }
		clear(&batch)
		append(&batch, ..c.queue[:])
		clear(&c.queue)
		sent := 0
		for f in batch { sent += len(f) }
		c.queued -= sent
		owed := make([dynamic]u32, context.temp_allocator)
		if c.queued < QUEUE_MOST / 2 {
			append(&owed, ..c.resync[:])
			clear(&c.resync)
		}
		sync.unlock(&c.qlock)
		// (small frames together: a key's echo and its neighbours in one write)
		ok := true
		clear(&gather)
		for f in batch {
			if len(gather) + len(f) > 256 * 1024 && len(gather) > 0 {
				ok = ok && c.link.write(c.link, gather[:])
				clear(&gather)
			}
			if len(f) > 256 * 1024 { ok = ok && c.link.write(c.link, f) } else { append(&gather, ..f) }
			delete(f)
		}
		if len(gather) > 0 { ok = ok && c.link.write(c.link, gather[:]) }
		if !ok { client_close(c); return }
		for id in owed {
			p := pane_get(c.server, id)
			if p == nil { continue }
			sync.lock(&p.lock)
			enqueue_snapshot(c, p)
			sync.unlock(&p.lock)
			pane_release(p)
		}
		free_all(context.temp_allocator)
	}
}

// What a client types: to the program at once (a write the system takes whole, in the order of the client's frames).
pty_send :: proc(p: ^Pane, text: string) { pty.write(p.pty, transmute([]u8)text) }
