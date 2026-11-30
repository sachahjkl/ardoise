package rex

// Rex control connection (GET /api/control, subprotocol rex.control.v1, API revision 24).
// One reader thread reads responses and server-pushed events; requests are thread-safe and matched by string id.

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

API_REVISION :: 24
CONTROL_PATH :: "/api/control"
CONTROL_SUBPROTOCOL :: "rex.control.v1"

Control_Hooks :: struct {
	user:  rawptr,
	// Called on the control reader thread for every server-pushed event message.
	// Unwraps Rex's event envelope (and inner session_event): event_name is the event's type,
	// session_id is set for session events, and payload holds the event's fields.
	event: proc(user: rawptr, event_name: string, session_id: string, payload: json.Value),
	// Called once when the control WebSocket closes.
	lost:  proc(user: rawptr),
}

Reply_Proc :: proc(user: rawptr, payload_json: string, err_code: string, err_msg: string)

@(private = "file")
Pending :: struct {
	done: Reply_Proc,
	user: rawptr,
	wait: ^Wait,
}

@(private = "file")
Wait :: struct {
	sema:     sync.Sema,
	payload:  string,
	err_code: string,
	err_msg:  string,
}

Control :: struct {
	ws:              ^WS,
	endpoint:        string,   // owned (for opening /api/data connections to the same server)
	hooks:           Control_Hooks,
	lock:            sync.Mutex,
	next_id:         i64,
	pending:         map[string]Pending,
	reader:          ^thread.Thread,
	client_id:       string,   // owned
	reconnect_token: string,   // owned; never logged
	api_revision:    int,
	max_msg_bytes:   int,
	closed:          bool,     // (atomic)
}

// Opens a control connection to the Rex server at `endpoint` (empty: local default socket), completes hello/welcome,
// and starts the reader thread.
control_connect :: proc(endpoint, app_name, app_version: string, hooks: Control_Hooks, reconnect_token := "", autostart := true) -> (c: ^Control, why: string) {
	tr, dwhy := dial_endpoint(endpoint, autostart)
	if tr == nil { return nil, dwhy }
	ws, wwhy := ws_open(tr, "rex", CONTROL_PATH, CONTROL_SUBPROTOCOL)
	if ws == nil { return nil, wwhy }

	when ODIN_OS == .Windows {
		plat :: "windows"
	} else when ODIN_OS == .Linux {
		plat :: "linux"
	} else {
		plat :: "other"
	}
	tok_part := reconnect_token != "" ? fmt.tprintf(`,"reconnect_token":%s`, json_quote(reconnect_token)) : ""
	hello := fmt.tprintf(
		`{{"type":"hello","api_revision":%d,"client":{{"kind":"app","platform":"%s","name":%s,"version":%s}}%s}}`,
		API_REVISION, plat, json_quote(app_name), json_quote(app_version), tok_part,
	)
	if !ws_send(ws, .Text, transmute([]u8)hello) {
		ws_destroy(ws)
		return nil, "failed to send Rex hello"
	}
	op, data, ok := ws_recv(ws, context.temp_allocator)
	if !ok || op != .Text {
		ws_destroy(ws)
		return nil, "Rex server did not answer hello"
	}
	v, err := json.parse(data, parse_integers = true, allocator = context.temp_allocator)
	if err != nil {
		ws_destroy(ws)
		return nil, "Rex welcome is not JSON"
	}
	if jstr(v, "type") != "welcome" || jstr(v, "protocol") != CONTROL_SUBPROTOCOL {
		ws_destroy(ws)
		return nil, "unexpected Rex welcome protocol"
	}
	context.allocator = runtime.heap_allocator()
	c = new(Control)
	c.ws = ws
	c.endpoint = strings.clone(endpoint)
	c.hooks = hooks
	c.pending = make(map[string]Pending)
	c.api_revision = int(jint(v, "api_revision", API_REVISION))
	if lim := jfield(v, "limits"); lim != nil {
		c.max_msg_bytes = int(jint(lim, "max_message_bytes", 1048576))
	} else {
		c.max_msg_bytes = 1048576
	}
	if cl := jfield(v, "client"); cl != nil {
		c.client_id = strings.clone(jstr(cl, "id"))
		c.reconnect_token = strings.clone(jstr(cl, "reconnect_token"))
	}
	c.reader = thread.create_and_start_with_poly_data(c, control_reader)
	return c, ""
}

control_destroy :: proc(c: ^Control) {
	if c == nil { return }
	sync.atomic_store(&c.closed, true)
	ws_send_close(c.ws, 1000)
	ws_close(c.ws)
	if c.reader != nil {
		thread.join(c.reader)
		thread.destroy(c.reader)
	}
	ws_destroy(c.ws)
	context.allocator = runtime.heap_allocator()
	for k in c.pending { delete(k) }
	delete(c.pending)
	delete(c.endpoint)
	delete(c.client_id)
	delete(c.reconnect_token)
	free(c)
}

// Sends a control API request asynchronously; `done` runs on the control reader thread (may be nil).
control_call :: proc(c: ^Control, method: string, payload_json := "", done: Reply_Proc = nil, user: rawptr = nil) -> bool {
	if c == nil || sync.atomic_load(&c.closed) {
		if done != nil { done(user, "", "closed", "connection closed") }
		return false
	}
	sync.lock(&c.lock)
	c.next_id += 1
	id_str := fmt.aprintf("%d", c.next_id, allocator = runtime.heap_allocator())
	if done != nil {
		c.pending[id_str] = {done = done, user = user}
	}
	sync.unlock(&c.lock)
	req: string
	if payload_json != "" {
		req = fmt.tprintf(`{{"type":"request","id":"%s","method":%s,"payload":%s}}`, id_str, json_quote(method), payload_json)
	} else {
		req = fmt.tprintf(`{{"type":"request","id":"%s","method":%s}}`, id_str, json_quote(method))
	}
	ok := ws_send(c.ws, .Text, transmute([]u8)req)
	if !ok {
		if done != nil {
			sync.lock(&c.lock)
			_, existed := c.pending[id_str]
			if existed {
				delete_key(&c.pending, id_str)
				delete(id_str, runtime.heap_allocator())
			}
			sync.unlock(&c.lock)
			if existed { done(user, "", "closed", "connection closed") }
		} else {
			delete(id_str, runtime.heap_allocator())
		}
		return false
	}
	if done == nil { delete(id_str, runtime.heap_allocator()) }
	return true
}

// Sends a control API request and waits for its response (never call from the UI thread or the control reader thread).
control_call_wait :: proc(c: ^Control, method: string, payload_json := "", timeout := 10 * time.Second, allocator := context.allocator) -> (result: string, err_code: string, err_msg: string) {
	if c == nil || sync.atomic_load(&c.closed) { return "", "closed", "connection closed" }
	w := new(Wait, runtime.heap_allocator())
	defer free(w, runtime.heap_allocator())
	sync.lock(&c.lock)
	c.next_id += 1
	id_str := fmt.aprintf("%d", c.next_id, allocator = runtime.heap_allocator())
	c.pending[id_str] = {wait = w}
	sync.unlock(&c.lock)
	req: string
	if payload_json != "" {
		req = fmt.tprintf(`{{"type":"request","id":"%s","method":%s,"payload":%s}}`, id_str, json_quote(method), payload_json)
	} else {
		req = fmt.tprintf(`{{"type":"request","id":"%s","method":%s}}`, id_str, json_quote(method))
	}
	if !ws_send(c.ws, .Text, transmute([]u8)req) {
		sync.lock(&c.lock)
		if _, has := c.pending[id_str]; has {
			delete_key(&c.pending, id_str)
			delete(id_str, runtime.heap_allocator())
		}
		sync.unlock(&c.lock)
		return "", "closed", "write failed"
	}
	if !sync.sema_wait_with_timeout(&w.sema, timeout) {
		sync.lock(&c.lock)
		if _, has := c.pending[id_str]; has {
			delete_key(&c.pending, id_str)
			delete(id_str, runtime.heap_allocator())
		}
		sync.unlock(&c.lock)
		return "", "timeout", "request timed out"
	}
	result = strings.clone(w.payload, allocator)
	err_code = strings.clone(w.err_code, allocator)
	err_msg = strings.clone(w.err_msg, allocator)
	delete(w.payload, runtime.heap_allocator())
	delete(w.err_code, runtime.heap_allocator())
	delete(w.err_msg, runtime.heap_allocator())
	return
}

@(private = "file")
control_reader :: proc(c: ^Control) {
	context.allocator = runtime.heap_allocator()
	defer {
		// Fail all waiting callers
		sync.lock(&c.lock)
		for k, p in c.pending {
			if p.wait != nil {
				p.wait.err_code = strings.clone("closed")
				p.wait.err_msg = strings.clone("connection closed")
				sync.sema_post(&p.wait.sema)
			} else if p.done != nil {
				p.done(p.user, "", "closed", "connection closed")
			}
			delete(k)
		}
		clear(&c.pending)
		sync.unlock(&c.lock)
		if !sync.atomic_load(&c.closed) && c.hooks.lost != nil { c.hooks.lost(c.hooks.user) }
	}
	for !sync.atomic_load(&c.closed) {
		op, data, ok := ws_recv(c.ws, context.temp_allocator)
		if !ok { return }
		if op != .Text { free_all(context.temp_allocator); continue }
		raw := string(data)
		v, err := json.parse(data, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { free_all(context.temp_allocator); continue }
		switch jstr(v, "type") {
		case "response":
			id := jstr(v, "id")
			p: Pending
			found := false
			sync.lock(&c.lock)
			if existing, has := c.pending[id]; has {
				// find exact owned key to delete
				for k in c.pending {
					if k == id {
						p = existing
						found = true
						delete_key(&c.pending, k)
						delete(k)
						break
					}
				}
			}
			sync.unlock(&c.lock)
			if found {
				err_obj := jfield(v, "error")
				ecode, emsg, payload := "", "", ""
				if err_obj != nil {
					ecode = jstr(err_obj, "code")
					emsg = jstr(err_obj, "message")
				} else {
					payload = json_extract_raw_field(raw, "payload")
				}
				if p.wait != nil {
					p.wait.payload = strings.clone(payload)
					p.wait.err_code = strings.clone(ecode)
					p.wait.err_msg = strings.clone(emsg)
					sync.sema_post(&p.wait.sema)
				} else if p.done != nil {
					p.done(p.user, payload, ecode, emsg)
				}
			}
		case "event":
			if c.hooks.event != nil {
				ev_name, sid, ev_pl := parse_event_envelope(v)
				if ev_name != "" {
					c.hooks.event(c.hooks.user, ev_name, sid, ev_pl)
				}
			}
		}
		free_all(context.temp_allocator)
	}
}

// Unwraps Rex's control event envelope:
//   {"type":"event","seq":N,"payload":{"type":"<name>","payload":<fields>}}
// When <name> is "session_event", unwraps one more level:
//   {"session_id":"...","event":{"type":"<inner>","payload":<fields>}}
@(private)
parse_event_envelope :: proc(v: json.Value) -> (name: string, session_id: string, payload: json.Value) {
	outer := jfield(v, "payload")
	if outer == nil { return }
	outer_type := jstr(outer, "type")
	outer_pl := jfield(outer, "payload")
	if outer_type == "session_event" {
		session_id = jstr(outer_pl, "session_id")
		inner := jfield(outer_pl, "event")
		if inner == nil { return }
		name = jstr(inner, "type")
		payload = jfield(inner, "payload")
		return
	}
	name = outer_type
	payload = outer_pl
	return
}

////////////////////////////////
// Minimal JSON helpers

json_quote :: proc(s: string, allocator := context.temp_allocator) -> string {
	sb := strings.builder_make(0, len(s) + 8, allocator)
	strings.write_byte(&sb, '"')
	for c in transmute([]u8)s {
		switch c {
		case '"':  strings.write_string(&sb, `\"`)
		case '\\': strings.write_string(&sb, `\\`)
		case '\n': strings.write_string(&sb, `\n`)
		case '\r': strings.write_string(&sb, `\r`)
		case '\t': strings.write_string(&sb, `\t`)
		case:
			if c < 0x20 { fmt.sbprintf(&sb, `\u%04x`, c) } else { strings.write_byte(&sb, c) }
		}
	}
	strings.write_byte(&sb, '"')
	return strings.to_string(sb)
}

jfield :: proc(v: json.Value, key: string) -> json.Value {
	obj, is := v.(json.Object)
	if !is { return nil }
	return obj[key]
}

jstr :: proc(v: json.Value, key: string, def := "") -> string {
	if s, ok := jfield(v, key).(json.String); ok { return s }
	return def
}

jint :: proc(v: json.Value, key: string, def: i64 = 0) -> i64 {
	#partial switch x in jfield(v, key) {
	case json.Integer: return x
	case json.Float:   return i64(x)
	}
	return def
}

// Extracts the raw JSON value substring for top-level key `name` (e.g. "payload") without re-marshalling.
@(private)
json_extract_raw_field :: proc(raw: string, name: string) -> string {
	needle := fmt.tprintf(`"%s":`, name)
	// Scan top-level JSON object keys only (depth 1) so nested "payload" keys are skipped.
	depth := 0
	in_str := false
	esc := false
	for i := 0; i < len(raw); i += 1 {
		c := raw[i]
		if in_str {
			if esc { esc = false } else if c == '\\' { esc = true } else if c == '"' { in_str = false }
			continue
		}
		if c == '"' {
			if depth == 1 && i + len(needle) <= len(raw) && raw[i : i + len(needle)] == needle {
				j := i + len(needle)
				for j < len(raw) && (raw[j] == ' ' || raw[j] == '\t' || raw[j] == '\n' || raw[j] == '\r') { j += 1 }
				start := j
				if start >= len(raw) { return "" }
				return raw[start : json_value_end(raw, start)]
			}
			in_str = true
			continue
		}
		if c == '{' || c == '[' { depth += 1 } else if c == '}' || c == ']' { depth -= 1 }
	}
	return ""
}

@(private = "file")
json_value_end :: proc(s: string, start: int) -> int {
	c := s[start]
	if c == '{' || c == '[' {
		d, in_str, esc := 0, false, false
		for i := start; i < len(s); i += 1 {
			ch := s[i]
			if in_str {
				if esc { esc = false } else if ch == '\\' { esc = true } else if ch == '"' { in_str = false }
				continue
			}
			if ch == '"' { in_str = true } else if ch == '{' || ch == '[' { d += 1 } else if ch == '}' || ch == ']' {
				d -= 1
				if d == 0 { return i + 1 }
			}
		}
		return len(s)
	}
	if c == '"' {
		esc := false
		for i := start + 1; i < len(s); i += 1 {
			ch := s[i]
			if esc { esc = false } else if ch == '\\' { esc = true } else if ch == '"' { return i + 1 }
		}
		return len(s)
	}
	i := start
	for i < len(s) && s[i] != ',' && s[i] != '}' && s[i] != ']' && s[i] != ' ' && s[i] != '\n' && s[i] != '\r' && s[i] != '\t' { i += 1 }
	return i
}
