// shellserver (in ardoise until it moves to the toolkit, where Tower uses it too): the shells of a person, owned by one
// server per account and machine, and the clients that attach to them. A server holds sessions, a session tabs, a tab a
// tree of panes; a pane is a pseudo-terminal (gt:pty) and a reference terminal (gt:vt) that answers what the program
// asks and keeps its screen for whoever attaches. The intent: src/md/api/protocol.md and src/md/data/sessions.md.
//
// The protocol: frames on a byte stream (a Unix socket, a named pipe, the standard input and output of `ssh host
// ardoise server --stdio`). A frame is its length (u32, little endian, the kind's byte included), its kind, its payload.
// What controls is JSON (requests, replies, events); what a pane says and what is typed in it are binary frames.
package shellserver

import "base:runtime"
import "core:encoding/endian"
import "core:sync"

PROTOCOL_VERSION :: 1
FRAME_MOST       :: 64 << 20   // (a snapshot of a long scrollback is the largest frame)

Frame_Kind :: enum u8 {
	Hello    = 1,    // JSON, both ways, first: versions (protocol, program, libghostty-vt's commit)
	Request  = 2,    // JSON {id, method, params}
	Reply    = 3,    // JSON {id, result} or {id, error}
	Event    = 4,    // JSON {event, ...}
	Output   = 10,   // pane u32, offset u64 (of its first byte), bytes: what the program wrote
	Input    = 11,   // pane u32, bytes: typed, pasted, the mouse
	Snapshot = 12,   // pane u32, offset u64, cols u16, rows u16, the terminal's snapshot (libghostty-vt's format)
	Size     = 13,   // pane u32, cols u16, rows u16, cell_w u16, cell_h u16: a client's grid (to the server), the pane's (to a client)
}

// A byte stream both ways: what a transport gives.
Link :: struct {
	data:   rawptr,
	read:   proc(l: ^Link, buf: []u8) -> (n: int, ok: bool),   // some bytes, or false at its end
	write:  proc(l: ^Link, data: []u8) -> bool,                // all of them, or false
	close:  proc(l: ^Link),                                    // the stream's end; a read waiting on it returns
	free:   proc(l: ^Link),
	// (one frame at a time on the stream: two threads that write would interleave their bytes)
	write_lock: sync.Mutex,
	// the reader's buffer
	buf:    [dynamic]u8,
	at:     int,
}

link_destroy :: proc(l: ^Link) {
	if l == nil { return }
	delete(l.buf)
	if l.free != nil { l.free(l) } else { free(l, runtime.heap_allocator()) }
}

// One frame, its parts written as one: a header, then each part.
frame_write :: proc(l: ^Link, kind: Frame_Kind, parts: ..[]u8) -> bool {
	total := 1
	for p in parts { total += len(p) }
	if total > FRAME_MOST { return false }
	head: [5]u8
	endian.put_u32(head[:4], .Little, u32(total))
	head[4] = u8(kind)
	sync.lock(&l.write_lock)
	defer sync.unlock(&l.write_lock)
	// (small frames, keys most of all, in one write: one packet, one wake of the other side)
	if total <= 4096 {
		buf: [4096 + 5]u8
		n := copy(buf[:], head[:])
		for p in parts { n += copy(buf[n:], p) }
		return l.write(l, buf[:n])
	}
	if !l.write(l, head[:]) { return false }
	for p in parts { if len(p) > 0 && !l.write(l, p) { return false } }
	return true
}

// The next frame: its kind and its payload, valid until the next read. False: the stream ended or broke the protocol.
frame_read :: proc(l: ^Link) -> (kind: Frame_Kind, payload: []u8, ok: bool) {
	if l.buf == nil { l.buf = make([dynamic]u8, 0, 256 * 1024, runtime.heap_allocator()) }
	// (what the last frame left: moved to the front once it is most of the buffer)
	if l.at > 0 && l.at >= len(l.buf) / 2 {
		copy(l.buf[:], l.buf[l.at:])
		resize(&l.buf, len(l.buf) - l.at)
		l.at = 0
	}
	fill :: proc(l: ^Link, need: int) -> bool {
		for len(l.buf) - l.at < need {
			if cap(l.buf) - len(l.buf) < 64 * 1024 { reserve(&l.buf, max(cap(l.buf) * 2, len(l.buf) + need)) }
			start := len(l.buf)
			resize(&l.buf, cap(l.buf))
			n, more := l.read(l, l.buf[start:])
			resize(&l.buf, start + max(n, 0))
			if !more || n <= 0 { return false }
		}
		return true
	}
	if !fill(l, 4) { return }
	size := int(endian.unchecked_get_u32le(l.buf[l.at:l.at + 4]))
	if size < 1 || size > FRAME_MOST { return }
	if !fill(l, 4 + size) { return }
	kind = Frame_Kind(l.buf[l.at + 4])
	payload = l.buf[l.at + 5:l.at + 4 + size]
	l.at += 4 + size
	return kind, payload, true
}

// The pane and the rest of a binary frame's payload.
pane_of :: proc(payload: []u8) -> (pane: u32, rest: []u8, ok: bool) {
	if len(payload) < 4 { return }
	return endian.unchecked_get_u32le(payload[:4]), payload[4:], true
}

// An Output or Snapshot frame's offset, after its pane.
offset_of :: proc(rest: []u8) -> (offset: u64, tail: []u8, ok: bool) {
	if len(rest) < 8 { return }
	return endian.unchecked_get_u64le(rest[:8]), rest[8:], true
}

put_u32 :: proc(b: []u8, v: u32) { endian.put_u32(b, .Little, v) }
put_u64 :: proc(b: []u8, v: u64) { endian.put_u64(b, .Little, v) }
put_u16 :: proc(b: []u8, v: u16) { endian.put_u16(b, .Little, v) }
get_u16 :: proc(b: []u8) -> u16 { return endian.unchecked_get_u16le(b) }

// A Size frame's payload.
Size :: struct { cols, rows, cell_w, cell_h: u16 }

size_frame :: proc(l: ^Link, pane: u32, s: Size) -> bool {
	b: [12]u8
	put_u32(b[0:4], pane)
	put_u16(b[4:6], s.cols); put_u16(b[6:8], s.rows); put_u16(b[8:10], s.cell_w); put_u16(b[10:12], s.cell_h)
	return frame_write(l, .Size, b[:])
}

size_read :: proc(rest: []u8) -> (s: Size, ok: bool) {
	if len(rest) < 8 { return }
	return {get_u16(rest[0:2]), get_u16(rest[2:4]), get_u16(rest[4:6]), get_u16(rest[6:8])}, true
}

