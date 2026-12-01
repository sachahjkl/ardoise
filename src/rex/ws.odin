package rex

// Minimal RFC 6455 WebSocket client (client-masked frames, text/binary/ping/pong/close, fragmentation reassembly)
// over an abstract byte Transport (Unix domain socket on Linux, named pipe / TCP on Windows).

import "base:runtime"
import "core:crypto"
import "core:encoding/base64"
import "core:encoding/endian"
import "core:fmt"
import "core:strings"
import "core:sync"
import http "gt:http"

Transport :: struct {
	read:  proc(t: ^Transport, buf: []u8) -> (n: int, ok: bool),
	write: proc(t: ^Transport, data: []u8) -> bool,
	close: proc(t: ^Transport),
	free:  proc(t: ^Transport),
}

WS_Opcode :: enum u8 {
	Continuation = 0x0,
	Text         = 0x1,
	Binary       = 0x2,
	Close        = 0x8,
	Ping         = 0x9,
	Pong         = 0xA,
}

WS :: struct {
	tr:         ^Transport,
	write_lock: sync.Mutex,
	rbuf:       [dynamic]u8,
	rpos:       int,
	closed:     bool,   // (atomic)
	net:        ^http.Socket,   // a server on the network: gt:http's socket, and no transport of ours
}

@(private = "file")
ws_fill :: proc(ws: ^WS, need: int) -> bool {
	if ws.rpos > 0 && (ws.rpos == len(ws.rbuf) || ws.rpos >= 65536) {
		rem := len(ws.rbuf) - ws.rpos
		if rem > 0 { copy(ws.rbuf[:rem], ws.rbuf[ws.rpos:]) }
		resize(&ws.rbuf, rem)
		ws.rpos = 0
	}
	tmp: [65536]u8
	for len(ws.rbuf) - ws.rpos < need {
		n, ok := ws.tr.read(ws.tr, tmp[:])
		if !ok || n <= 0 { return false }
		append(&ws.rbuf, ..tmp[:n])
	}
	return true
}

@(private = "file")
ws_take :: proc(ws: ^WS, n: int) -> ([]u8, bool) {
	if !ws_fill(ws, n) { return nil, false }
	out := ws.rbuf[ws.rpos : ws.rpos + n]
	ws.rpos += n
	return out, true
}

// Performs an HTTP/1.1 WebSocket upgrade on `tr` to `path` requesting `subprotocol`. Takes ownership of `tr`.
ws_open :: proc(tr: ^Transport, host, path, subprotocol: string) -> (ws: ^WS, why: string) {
	if tr == nil { return nil, "no transport" }
	context.allocator = runtime.heap_allocator()
	nonce: [16]u8
	crypto.rand_bytes(nonce[:])
	key := base64.encode(nonce[:], allocator = context.temp_allocator)
	req := fmt.tprintf(
		"GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Protocol: %s\r\n\r\n",
		path, host, key, subprotocol,
	)
	if !tr.write(tr, transmute([]u8)req) {
		tr.close(tr); tr.free(tr)
		return nil, "websocket upgrade write failed"
	}
	ws = new(WS)
	ws.tr = tr
	ws.rbuf = make([dynamic]u8, 0, 4096)
	// Read until 


	hdr_end := -1
	tmp: [4096]u8
	for len(ws.rbuf) < 16384 {
		n, ok := tr.read(tr, tmp[:])
		if !ok || n <= 0 {
			ws_destroy(ws)
			return nil, "websocket upgrade closed"
		}
		append(&ws.rbuf, ..tmp[:n])
		if idx := strings.index(string(ws.rbuf[:]), "\r\n\r\n"); idx >= 0 {
			hdr_end = idx + 4
			break
		}
	}
	if hdr_end < 0 {
		ws_destroy(ws)
		return nil, "websocket upgrade header too large"
	}
	hdr := string(ws.rbuf[:hdr_end])
	line_end := strings.index(hdr, "\r\n")
	status_line := line_end >= 0 ? hdr[:line_end] : hdr
	if !strings.contains(status_line, " 101 ") {
		ws_destroy(ws)
		return nil, fmt.tprintf("websocket upgrade rejected: %s", status_line)
	}
	ws.rpos = hdr_end
	return ws, ""
}

ws_close :: proc(ws: ^WS) {
	if ws == nil { return }
	if sync.atomic_exchange(&ws.closed, true) { return }
	if ws.net != nil { http.ws_stop(ws.net); return }
	ws.tr.close(ws.tr)
}

ws_send_close :: proc(ws: ^WS, code: u16 = 1000) {
	if ws == nil || sync.atomic_load(&ws.closed) { return }
	payload: [2]u8
	endian.put_u16(payload[:], .Big, code)
	_ = ws_send(ws, .Close, payload[:])
}

ws_destroy :: proc(ws: ^WS) {
	if ws == nil { return }
	ws_close(ws)
	if ws.net != nil { http.ws_close(ws.net) } else { ws.tr.free(ws.tr) }
	delete(ws.rbuf)
	free(ws, runtime.heap_allocator())
}

// Thread-safe masked client WebSocket frame write.
ws_send :: proc(ws: ^WS, op: WS_Opcode, payload: []u8) -> bool {
	if ws == nil || sync.atomic_load(&ws.closed) { return false }
	if ws.net != nil {
		// (the system's client answers pings and closes: only the messages are ours)
		#partial switch op {
		case .Text:   return http.ws_send(ws.net, payload, .Text) == .None
		case .Binary: return http.ws_send(ws.net, payload, .Binary) == .None
		}
		return true
	}
	sync.lock(&ws.write_lock)
	defer sync.unlock(&ws.write_lock)
	if sync.atomic_load(&ws.closed) { return false }
	mask: [4]u8
	crypto.rand_bytes(mask[:])
	hdr: [14]u8
	hlen := 0
	hdr[0] = 0x80 | u8(op)
	n := len(payload)
	switch {
	case n < 126:
		hdr[1] = 0x80 | u8(n)
		hlen = 2
	case n < 65536:
		hdr[1] = 0x80 | 126
		endian.put_u16(hdr[2:4], .Big, u16(n))
		hlen = 4
	case:
		hdr[1] = 0x80 | 127
		endian.put_u64(hdr[2:10], .Big, u64(n))
		hlen = 10
	}
	copy(hdr[hlen:hlen + 4], mask[:])
	hlen += 4

	frame := make([]u8, hlen + n, context.temp_allocator)
	copy(frame[:hlen], hdr[:hlen])
	for b, i in payload { frame[hlen + i] = b ~ mask[i & 3] }
	return ws.tr.write(ws.tr, frame)
}

// Reads one complete WebSocket message (reassembling continuations and automatically answering Pings with Pong).
// Returns payload allocated in `allocator`.
ws_recv :: proc(ws: ^WS, allocator := context.temp_allocator) -> (op: WS_Opcode, payload: []u8, ok: bool) {
	if ws == nil { return }
	if ws.net != nil {
		m, err := http.ws_recv(ws.net)
		if err != .None || m.kind == .Close { return .Close, nil, false }
		out := make([]u8, len(m.data), allocator)
		copy(out, m.data)
		return m.kind == .Binary ? .Binary : .Text, out, true
	}
	msg := make([dynamic]u8, 0, 256, allocator)
	msg_op := WS_Opcode.Continuation
	for !sync.atomic_load(&ws.closed) {
		head, hok := ws_take(ws, 2)
		if !hok { delete(msg); return {}, nil, false }
		fin := (head[0] & 0x80) != 0
		fop := WS_Opcode(head[0] & 0x0f)
		masked := (head[1] & 0x80) != 0
		ln := u64(head[1] & 0x7f)
		if ln == 126 {
			ext, eok := ws_take(ws, 2)
			if !eok { delete(msg); return {}, nil, false }
			v, _ := endian.get_u16(ext, .Big)
			ln = u64(v)
		} else if ln == 127 {
			ext, eok := ws_take(ws, 8)
			if !eok { delete(msg); return {}, nil, false }
			v, _ := endian.get_u64(ext, .Big)
			ln = v
		}
		if ln > 32 * 1024 * 1024 { delete(msg); return {}, nil, false }
		mask: [4]u8
		if masked {
			m, mok := ws_take(ws, 4)
			if !mok { delete(msg); return {}, nil, false }
			copy(mask[:], m)
		}
		body, bok := ws_take(ws, int(ln))
		if !bok { delete(msg); return {}, nil, false }
		if masked {
			for i in 0 ..< len(body) { body[i] ~= mask[i & 3] }
		}
		#partial switch fop {
		case .Ping:
			_ = ws_send(ws, .Pong, body)
			continue
		case .Pong:
			continue
		case .Close:
			delete(msg)
			return .Close, nil, false
		case .Text, .Binary:
			msg_op = fop
			append(&msg, ..body)
			if fin { return msg_op, msg[:], true }
		case .Continuation:
			append(&msg, ..body)
			if fin { return msg_op, msg[:], true }
		}
	}
	delete(msg)
	return {}, nil, false
}
