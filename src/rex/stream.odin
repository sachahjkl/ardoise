package rex

// Rex terminal data stream (GET /api/data, subprotocol rex.data.terminal.v1):
//   1. Client sends 17-byte binary HELLO (0x01 + 16-byte raw ticket decoded from base64url).
//   2. Server replies 32-byte binary WELCOME (0x81 + 16-byte reconnect token + 3 zero bytes + u32 resume_ms + u64 nonce).
//   3. Server streams binary chunks: initial Ghostty binary snapshot ("GHOSTSNP"...) up to the first
//      ESC _ rex1;<nonce>;<json> ESC , then raw PTY VT bytes interleaved with nonce-verified rex1 APC control messages
//      (resize, theme, child_exited).

import "base:runtime"
import "core:encoding/base64"
import "core:encoding/endian"
import "core:encoding/json"
import "core:fmt"
import "core:sync"
import "core:thread"

DATA_PATH        :: "/api/data"
DATA_SUBPROTOCOL :: "rex.data.terminal.v1"

Stream_Hooks :: struct {
	user:         rawptr,
	// Initial Ghostty binary snapshot ("GHOSTSNP"...) and the initial resize dimensions from the following rex1 APC.
	snapshot:     proc(user: rawptr, data: []u8, cols, rows, cell_w, cell_h: int),
	// Raw terminal VT output bytes (after stripping nonce-verified rex1 APC messages).
	output:       proc(user: rawptr, data: []u8),
	// Server-authoritative terminal resize (cols, rows, cell px).
	resize:       proc(user: rawptr, cols, rows, cell_w, cell_h: int),
	// Terminal program exited with exit_code.
	child_exited: proc(user: rawptr, exit_code: int),
	// Stream ended (either closed cleanly or disconnected).
	closed:       proc(user: rawptr, ok: bool),
}

Stream :: struct {
	ws:              ^WS,
	hooks:           Stream_Hooks,
	reader:          ^thread.Thread,
	nonce:           u64,
	nonce_prefix:    string,   // "_rex1;<nonce>;" (heap)
	reconnect_token: [16]u8,
	bytes_consumed:  u64,      // exact byte count of binary stream payloads processed (for RESUME)
	stopping:        bool,     // (atomic)
}

// Decodes a 22-char unpadded base64url Rex ticket into 16 raw bytes.
@(private = "file")
decode_ticket :: proc(b64url: string) -> (out: [16]u8, ok: bool) {
	// Convert URL-safe alphabet and pad to multiple of 4
	pad := (4 - len(b64url) % 4) % 4
	buf := make([]u8, len(b64url) + pad, context.temp_allocator)
	for c, i in transmute([]u8)b64url {
		switch c {
		case '-': buf[i] = '+'
		case '_': buf[i] = '/'
		case:     buf[i] = c
		}
	}
	for i in 0 ..< pad { buf[len(b64url) + i] = '=' }
	dec, err := base64.decode(string(buf), allocator = context.temp_allocator)
	if err != nil || len(dec) != 16 { return {}, false }
	copy(out[:], dec)
	return out, true
}

// Opens a rex.data.terminal.v1 stream using a one-time base64url ticket from data.connect / session.bootstrap.
stream_open :: proc(endpoint, ticket_b64: string, hooks: Stream_Hooks) -> (st: ^Stream, why: string) {
	ticket, tok_ok := decode_ticket(ticket_b64)
	if !tok_ok { return nil, "malformed Rex data ticket" }
	tr, dwhy := dial_endpoint(endpoint, autostart = false)
	if tr == nil { return nil, dwhy }
	ws, wwhy := ws_open(tr, "rex", DATA_PATH, DATA_SUBPROTOCOL)
	if ws == nil { return nil, wwhy }

	hello: [17]u8
	hello[0] = 0x01
	copy(hello[1:17], ticket[:])
	if !ws_send(ws, .Binary, hello[:]) {
		ws_destroy(ws)
		return nil, "failed to send Rex data HELLO"
	}
	op, wdata, wok := ws_recv(ws, context.temp_allocator)
	if !wok || op != .Binary || len(wdata) < 2 {
		ws_destroy(ws)
		return nil, "Rex data server did not answer HELLO"
	}
	if wdata[0] == 0x82 {
		reason := wdata[1]
		ws_destroy(ws)
		return nil, fmt.tprintf("Rex data handshake rejected (0x%02x)", reason)
	}
	if wdata[0] != 0x81 || len(wdata) != 32 {
		ws_destroy(ws)
		return nil, "unexpected Rex data WELCOME"
	}
	context.allocator = runtime.heap_allocator()
	st = new(Stream)
	st.ws = ws
	st.hooks = hooks
	copy(st.reconnect_token[:], wdata[1:17])
	st.nonce, _ = endian.get_u64(wdata[24:32], .Little)
	st.nonce_prefix = fmt.aprintf("\x1b_rex1;%d;", st.nonce)
	st.reader = thread.create_and_start_with_poly_data(st, stream_reader)
	return st, ""
}

stream_close :: proc(st: ^Stream) {
	if st == nil { return }
	sync.atomic_store(&st.stopping, true)
	ws_send_close(st.ws, 1000)
	ws_close(st.ws)
	if st.reader != nil {
		thread.join(st.reader)
		thread.destroy(st.reader)
	}
	ws_destroy(st.ws)
	delete(st.nonce_prefix, runtime.heap_allocator())
	free(st, runtime.heap_allocator())
}

@(private = "file")
stream_reader :: proc(st: ^Stream) {
	context.allocator = runtime.heap_allocator()
	pending := make([dynamic]u8, 0, 8192)
	defer delete(pending)
	got_snapshot := false
	prefix := transmute([]u8)st.nonce_prefix
	clean := false
	defer if st.hooks.closed != nil { st.hooks.closed(st.hooks.user, clean) }

	for !sync.atomic_load(&st.stopping) {
		op, chunk, ok := ws_recv(st.ws, context.temp_allocator)
		if !ok {
			clean = sync.atomic_load(&st.stopping)
			return
		}
		if op != .Binary || len(chunk) == 0 {
			free_all(context.temp_allocator)
			continue
		}
		st.bytes_consumed += u64(len(chunk))
		append(&pending, ..chunk)

		if !got_snapshot {
			// Initial binary stream starts with Ghostty snapshot ("GHOSTSNP"...) terminated by the first rex1;<nonce>; APC.
			idx := bytes_index(pending[:], prefix)
			if idx < 0 {
				free_all(context.temp_allocator)
				continue
			}
			// Wait for the APC terminator (ESC )
			st_end := bytes_index(pending[idx + len(prefix):], {0x1b, '\\'})
			if st_end < 0 {
				free_all(context.temp_allocator)
				continue
			}
			snap := pending[:idx]
			apc_json := pending[idx + len(prefix) : idx + len(prefix) + st_end]
			after := idx + len(prefix) + st_end + 2
			cols, rows, cw, ch := 80, 24, 0, 0
			if v, err := json.parse(apc_json, parse_integers = true, allocator = context.temp_allocator); err == nil {
				if jstr(v, "type") == "resize" {
					cols = int(jint(v, "cols", 80))
					rows = int(jint(v, "rows", 24))
					cw = int(jint(v, "cell_width_px", 0))
					ch = int(jint(v, "cell_height_px", 0))
				}
			}
			got_snapshot = true
			if st.hooks.snapshot != nil { st.hooks.snapshot(st.hooks.user, snap, cols, rows, cw, ch) }
			rem := len(pending) - after
			if rem > 0 { copy(pending[:rem], pending[after:]) }
			resize(&pending, rem)
		}

		// Drain raw PTY output, intercepting any nonce-verified ESC _ rex1;<nonce>;<json> ESC  control sequences.
		for len(pending) > 0 {
			idx := bytes_index(pending[:], prefix)
			if idx < 0 {
				// Keep a trailing tail that could be a partial prefix match (up to len(prefix) - 1 bytes).
				keep := partial_prefix_tail(pending[:], prefix)
				emit := len(pending) - keep
				if emit > 0 && st.hooks.output != nil { st.hooks.output(st.hooks.user, pending[:emit]) }
				if keep > 0 && emit > 0 { copy(pending[:keep], pending[emit:]) }
				resize(&pending, keep)
				break
			}
			if idx > 0 && st.hooks.output != nil { st.hooks.output(st.hooks.user, pending[:idx]) }
			st_end := bytes_index(pending[idx + len(prefix):], {0x1b, '\\'})
			if st_end < 0 {
				// Shift so the incomplete APC starts at index 0 and wait for the next chunk.
				rem := len(pending) - idx
				if idx > 0 { copy(pending[:rem], pending[idx:]) }
				resize(&pending, rem)
				break
			}
			apc_json := pending[idx + len(prefix) : idx + len(prefix) + st_end]
			handle_rex_apc(st, apc_json)
			after := idx + len(prefix) + st_end + 2
			rem := len(pending) - after
			if rem > 0 { copy(pending[:rem], pending[after:]) }
			resize(&pending, rem)
		}
		free_all(context.temp_allocator)
	}
	clean = true
}

@(private = "file")
handle_rex_apc :: proc(st: ^Stream, raw: []u8) {
	v, err := json.parse(raw, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }
	switch jstr(v, "type") {
	case "resize":
		if st.hooks.resize != nil {
			st.hooks.resize(st.hooks.user, int(jint(v, "cols", 80)), int(jint(v, "rows", 24)), int(jint(v, "cell_width_px", 0)), int(jint(v, "cell_height_px", 0)))
		}
	case "child_exited":
		if st.hooks.child_exited != nil {
			st.hooks.child_exited(st.hooks.user, int(jint(v, "exit_code", 0)))
		}
	}
}

@(private = "file")
bytes_index :: proc(hay, needle: []u8) -> int {
	if len(needle) == 0 || len(needle) > len(hay) { return -1 }
	first := needle[0]
	limit := len(hay) - len(needle)
	for i := 0; i <= limit; i += 1 {
		if hay[i] != first { continue }
		match := true
		for j := 1; j < len(needle); j += 1 {
			if hay[i + j] != needle[j] { match = false; break }
		}
		if match { return i }
	}
	return -1
}

// Returns how many trailing bytes of `buf` match a non-empty proper prefix of `needle`.
@(private = "file")
partial_prefix_tail :: proc(buf, needle: []u8) -> int {
	max_k := min(len(buf), len(needle) - 1)
	for k := max_k; k > 0; k -= 1 {
		ok := true
		off := len(buf) - k
		for j := 0; j < k; j += 1 {
			if buf[off + j] != needle[j] { ok = false; break }
		}
		if ok { return k }
	}
	return 0
}
