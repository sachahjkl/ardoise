package shellserver

// The server's API: every method a client may call, in one table that describes itself (api.list, api.describe). The
// window, the command line and a script call the same methods; the window adds the binary frames of the panes it shows.
// A request runs on its client's reader thread; one that waits for a pane's end (pane.run with wait) answers later.

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import pty "../pty"
import vt "../vt"

Method :: struct {
	name:    string,
	params:  string,   // its parameters, as a JSON Schema's properties (the description api.describe gives)
	doc:     string,
	run:     proc(c: ^Client_Conn, id: i64, params: json.Value) -> (result: string, why: string, later: bool),
}

@(rodata)
METHODS := [?]Method{
	{"server.info", `{}`, "the server: its version, its protocol, libghostty-vt's commit, its process", m_server_info},
	{"server.stop", `{}`, "the server ends: every pane's program is hung up, the sessions are kept on disk", m_server_stop},
	{"api.list", `{}`, "the methods", m_api_list},
	{"api.describe", `{"method":{"type":"string"}}`, "a method's parameters and what it does", m_api_describe},
	{"events.subscribe", `{}`, "the sessions' events come to this client (sessions, bell, notify, clipboard, exit)", m_subscribe},
	{"session.list", `{"group":{"type":"string"},"dir":{"type":"string"}}`, "the sessions, their tabs, their layouts and their panes (with group or dir: those of that group or folder)", m_session_list},
	{"session.new", `{"name":{"type":"string"},"dir":{"type":"string"},"group":{"type":"string"},"command":{"type":"array","items":{"type":"string"}},"cols":{"type":"integer"},"rows":{"type":"integer"}}`, "a session, its first tab and pane", m_session_new},
	{"session.rename", `{"session":{"type":"integer"},"name":{"type":"string"}}`, "a session's name", m_session_rename},
	{"session.kill", `{"session":{"type":"integer"}}`, "a session's panes hung up; it goes with them", m_session_kill},
	{"session.select", `{"session":{"type":"integer"},"tab":{"type":"integer"}}`, "the tab a session shows", m_session_select},
	{"tab.new", `{"session":{"type":"integer"},"dir":{"type":"string"},"command":{"type":"array","items":{"type":"string"}},"cols":{"type":"integer"},"rows":{"type":"integer"}}`, "a tab in a session, its pane in `dir` (or the active pane's folder)", m_tab_new},
	{"tab.rename", `{"tab":{"type":"integer"},"title":{"type":"string"}}`, "a tab's title (\"\": its pane's)", m_tab_rename},
	{"tab.move", `{"tab":{"type":"integer"},"index":{"type":"integer"}}`, "a tab's place in its session", m_tab_move},
	{"tab.close", `{"tab":{"type":"integer"}}`, "a tab's panes hung up", m_tab_close},
	{"pane.split", `{"pane":{"type":"integer"},"axis":{"enum":["right","down"]},"ratio":{"type":"number"},"dir":{"type":"string"},"command":{"type":"array","items":{"type":"string"}}}`, "a pane beside another, in its folder", m_pane_split},
	{"pane.ratio", `{"tab":{"type":"integer"},"path":{"type":"string"},"ratio":{"type":"number"}}`, "the first part's share of a split, the split by its path from the layout's root (\"\": the root, \"ab\": its first part's second)", m_pane_ratio},
	{"pane.focus", `{"pane":{"type":"integer"}}`, "the pane with the keyboard in its tab, its tab shown", m_pane_focus},
	{"pane.close", `{"pane":{"type":"integer"}}`, "a pane's program hung up", m_pane_close},
	{"pane.attach", `{"pane":{"type":"integer"},"cols":{"type":"integer"},"rows":{"type":"integer"},"cell_w":{"type":"integer"},"cell_h":{"type":"integer"},"from":{"type":"integer"}}`, "a pane's stream to this client: its snapshot (or its bytes from `from`), then its output", m_pane_attach},
	{"pane.detach", `{"pane":{"type":"integer"}}`, "a pane's stream stops; this client's size no longer counts", m_pane_detach},
	{"pane.send", `{"pane":{"type":"integer"},"text":{"type":"string"}}`, "text typed into a pane", m_pane_send},
	{"pane.capture", `{"pane":{"type":"integer"},"format":{"enum":["text","vt","html"]}}`, "a pane's screen and scrollback as text, VT or HTML", m_pane_capture},
	{"pane.run", `{"session":{"type":"integer"},"command":{"type":"array","items":{"type":"string"}},"dir":{"type":"string"},"wait":{"type":"boolean"},"keep":{"type":"boolean"},"capture":{"type":"boolean"}}`, "a command in a new tab; with wait, the answer comes at its end with its exit code (and its output with capture)", m_pane_run},
	{"theme.set", `{"background":{"type":"integer"},"foreground":{"type":"integer"},"cursor":{"type":"integer"},"palette":{"type":"array"},"dark":{"type":"boolean"}}`, "the colours the panes answer with (OSC 10, 11, 4; the colour scheme report)", m_theme_set},
	{"resume.rules", `{"programs":{"type":"array","items":{"type":"string"}}}`, "the programs whose resume commands run after a restart (OSC 7577); none by default", m_resume_rules},
}

@(private = "file")
request :: proc(c: ^Client_Conn, payload: []u8) {
	v, err := json.parse(payload, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }
	id := field_int(v, "id")
	method := field_text(v, "method")
	for m in METHODS {
		if m.name != method { continue }
		result, why, later := m.run(c, id, field(v, "params"))
		if later { return }
		if why != "" { reply_error(c, id, why) } else { reply(c, id, result == "" ? "{}" : result) }
		return
	}
	reply_error(c, id, fmt.tprintf("no method %s", method))
}

// (request is reached from conn.odin's reader)
handle_request :: proc(c: ^Client_Conn, payload: []u8) { request(c, payload) }

////////////////////////////////
// The model as JSON

// The sessions' event: the whole model, small (a few hundred bytes per pane). Under the server's lock.
sessions_event :: proc(s: ^Server) -> string {
	return fmt.tprintf(`{{"event":"sessions","data":%s}}`, sessions_json(s))
}

// (group, dir: "" every session; else those of that group, or of that folder)
sessions_json :: proc(s: ^Server, group := "", dir := "") -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"sessions":[`)
	shown := 0
	for sess in s.sessions {
		if group != "" && sess.group != group { continue }
		if dir != "" && sess.dir != dir { continue }
		if shown > 0 { strings.write_byte(&b, ',') }
		shown += 1
		fmt.sbprintf(&b, `{{"id":%d,"name":%s,"dir":%s,"group":%s,"active":%d,"tabs":[`, sess.id, json_quote(sess.name), json_quote(sess.dir), json_quote(sess.group), sess.active)
		for t, ti in sess.tabs {
			if ti > 0 { strings.write_byte(&b, ',') }
			fmt.sbprintf(&b, `{{"id":%d,"title":%s,"active":%d,"layout":`, t.id, json_quote(t.title), t.active)
			layout_json(&b, t.root)
			strings.write_string(&b, `,"panes":[`)
			ids := make([dynamic]u32, context.temp_allocator)
			node_panes(t.root, &ids)
			for id, pi in ids {
				if pi > 0 { strings.write_byte(&b, ',') }
				if p := s.panes[id]; p != nil { pane_json(&b, p) } else { fmt.sbprintf(&b, `{{"id":%d}}`, id) }
			}
			strings.write_string(&b, "]}")
		}
		strings.write_string(&b, "]}")
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b)
}

layout_json :: proc(b: ^strings.Builder, n: ^Node) {
	if n == nil { strings.write_string(b, "null"); return }
	if n.a == nil { fmt.sbprintf(b, `{{"pane":%d}}`, n.pane); return }
	fmt.sbprintf(b, `{{"split":%s,"ratio":%.4f,"a":`, n.axis == .Right ? `"right"` : `"down"`, n.ratio)
	layout_json(b, n.a)
	strings.write_string(b, `,"b":`)
	layout_json(b, n.b)
	strings.write_byte(b, '}')
}

// A pane's state; its most urgent status (blocked, error, working, done, idle) first. Under the server's lock.
pane_json :: proc(b: ^strings.Builder, p: ^Pane) {
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	fmt.sbprintf(b, `{{"id":%d,"title":%s,"pwd":%s,"dir":%s,"program":%s,"cols":%d,"rows":%d,"progress":%d,"progress_error":%v,"bell":%v,"last_exit":%d,"exited":%v,"exit_code":%d,"offset":%d`,
		p.id, json_quote(p.title), json_quote(p.pwd), json_quote(p.dir), json_quote(p.program), p.size.cols, p.size.rows,
		p.progress, p.progress_error, p.bell, p.last_exit, p.exited, p.exit_code, p.offset)
	if st, has := status_urgent(p); has {
		fmt.sbprintf(b, `,"status":{{"state":%s,"kind":%s,"app":%s,"title":%s,"message":%s,"progress":%d}}`,
			json_quote(st.state), json_quote(st.kind), json_quote(st.app), json_quote(st.title), json_quote(st.message), st.progress)
	}
	if p.resume.argv != nil {
		strings.write_string(b, `,"resume":[`)
		for a, i in p.resume.argv { if i > 0 { strings.write_byte(b, ',') }; json_quote_into(b, a) }
		strings.write_byte(b, ']')
	}
	strings.write_byte(b, '}')
}

@(private = "file")
status_urgent :: proc(p: ^Pane) -> (st: Status, ok: bool) {
	rank :: proc(state: string) -> int {
		switch state {
		case "blocked": return 5
		case "error":   return 4
		case "working": return 3
		case "done":    return 2
		case "idle":    return 1
		}
		return 0
	}
	best := -1
	for r, i in p.statuses { if best < 0 || rank(r.state) > rank(p.statuses[best].state) { best = i } }
	if best < 0 { return }
	return p.statuses[best], true
}

////////////////////////////////
// Lookups (under the server's lock)

session_of :: proc(s: ^Server, id: u32) -> ^Session {
	for x in s.sessions { if x.id == id { return x } }
	return nil
}

tab_of :: proc(s: ^Server, id: u32) -> (^Session, ^Tab) {
	for sess in s.sessions { for t in sess.tabs { if t.id == id { return sess, t } } }
	return nil, nil
}

tab_of_pane :: proc(s: ^Server, pane: u32) -> (^Session, ^Tab) {
	for sess in s.sessions { for t in sess.tabs { if leaf, _ := node_find(t.root, pane); leaf != nil { return sess, t } } }
	return nil, nil
}

// The folder a pane is in now: what the program said (OSC 7), else what the system says, else where it started.
pane_folder :: proc(p: ^Pane) -> string {
	if p == nil { return "" }
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	return strings.clone(p.pwd != "" ? p.pwd : p.dir, context.temp_allocator)
}

@(private = "file")
size_param :: proc(params: json.Value) -> Size {
	return {cols = u16(field_int(params, "cols", 80)), rows = u16(field_int(params, "rows", 24)), cell_w = u16(field_int(params, "cell_w")), cell_h = u16(field_int(params, "cell_h"))}
}

@(private = "file")
ids_json :: proc(sess, tab, pane: u32) -> string {
	return fmt.tprintf(`{{"session":%d,"tab":%d,"pane":%d}}`, sess, tab, pane)
}

////////////////////////////////
// The methods

@(private = "file")
m_server_info :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	return fmt.tprintf(`{{"program":%s,"version":%s,"protocol":%d,"vt":%s}}`, json_quote(s.opts.program), json_quote(s.opts.version), PROTOCOL_VERSION, json_quote(s.opts.vt_commit)), "", false
}

@(private = "file")
m_server_stop :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	reply(c, id, "{}")
	server_stop(c.server)
	return "", "", true
}

@(private = "file")
m_api_list :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	b := strings.builder_make(context.temp_allocator)
	strings.write_string(&b, `{"methods":[`)
	for m, i in METHODS {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, `{{"name":%s,"doc":%s}}`, json_quote(m.name), json_quote(m.doc))
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b), "", false
}

@(private = "file")
m_api_describe :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	name := field_text(params, "method")
	for m in METHODS {
		if m.name == name {
			return fmt.tprintf(`{{"name":%s,"doc":%s,"params":{{"type":"object","properties":%s}}}}`, json_quote(m.name), json_quote(m.doc), m.params), "", false
		}
	}
	return "", fmt.tprintf("no method %s", name), false
}

@(private = "file")
m_subscribe :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	c.subscribed = true
	// (its first event at once, in the order of its reply: the window draws its tabs before its first frame)
	reply(c, id, "{}")
	enqueue_event(c, sessions_event(s))
	return "", "", true
}

@(private = "file")
m_session_list :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	return sessions_json(s, field_text(params, "group"), field_text(params, "dir")), "", false
}

@(private = "file")
sess_dir_of :: proc(dir: string, p: ^Pane) -> string { return dir != "" ? dir : p.dir }

// A session with its first tab: in the person's home, or `dir`.
session_add :: proc(s: ^Server, name, dir: string, command: []string, size: Size, group := "") -> (sess: ^Session, t: ^Tab, p: ^Pane) {
	p = pane_start(s, dir, command, size)
	if p == nil { return }
	sess = new(Session)
	sess.id = next_id(s)
	// (no name given: its folder's, the last part of it; two of one folder: a number after the second)
	n := name
	if n == "" {
		folder := strings.trim_right(sess_dir_of(dir, p), "/\\")
		n = folder[strings.last_index_any(folder, "/\\") + 1:]
		if n == "" { n = "~" }
		same := 0
		for x in s.sessions { if x.name == n || strings.has_prefix(x.name, strings.concatenate({n, " "}, context.temp_allocator)) { same += 1 } }
		if same > 0 { n = fmt.tprintf("%s %d", n, same + 1) }
	}
	sess.name = strings.clone(n)
	sess.group = strings.clone(group)
	sess.dir = strings.clone(dir != "" ? dir : p.dir)
	t = new(Tab)
	t.id = next_id(s)
	t.root = node_leaf(p.id)
	t.active = p.id
	append(&sess.tabs, t)
	sess.active = t.id
	append(&s.sessions, sess)
	changed(s)
	return
}

@(private = "file")
m_session_new :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess, t, p := session_add(s, field_text(params, "name"), field_text(params, "dir"), field_strings(params, "command"), size_param(params), field_text(params, "group"))
	if p == nil { return "", "the shell did not start", false }
	return ids_json(sess.id, t.id, p.id), "", false
}

@(private = "file")
m_session_rename :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess := session_of(s, u32(field_int(params, "session")))
	if sess == nil { return "", "no such session", false }
	set_text(&sess.name, field_text(params, "name"))
	changed(s)
	return "", "", false
}

@(private = "file")
m_session_kill :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess := session_of(s, u32(field_int(params, "session")))
	if sess == nil { return "", "no such session", false }
	for t in sess.tabs {
		ids := make([dynamic]u32, context.temp_allocator)
		node_panes(t.root, &ids)
		for pid in ids { if p := s.panes[pid]; p != nil { pane_close(p) } }
	}
	return "", "", false
}

@(private = "file")
m_session_select :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess := session_of(s, u32(field_int(params, "session")))
	if sess == nil { return "", "no such session", false }
	tab := u32(field_int(params, "tab"))
	for t in sess.tabs { if t.id == tab { sess.active = tab; changed(s) } }
	return "", "", false
}

@(private = "file")
m_tab_new :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess := session_of(s, u32(field_int(params, "session")))
	if sess == nil { return "", "no such session", false }
	dir := field_text(params, "dir")
	if dir == "" {
		// (beside the pane with the keyboard: its folder)
		for t in sess.tabs { if t.id == sess.active { dir = pane_folder(s.panes[t.active]) } }
		if dir == "" { dir = sess.dir }
	}
	p := pane_start(s, dir, field_strings(params, "command"), size_param(params))
	if p == nil { return "", "the shell did not start", false }
	t := new(Tab)
	t.id = next_id(s)
	t.root = node_leaf(p.id)
	t.active = p.id
	// (after the tab shown, as a browser opens one)
	at := len(sess.tabs)
	for x, i in sess.tabs { if x.id == sess.active { at = i + 1 } }
	inject_at(&sess.tabs, at, t)
	sess.active = t.id
	changed(s)
	return ids_json(sess.id, t.id, p.id), "", false
}

@(private = "file")
m_tab_rename :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	_, t := tab_of(s, u32(field_int(params, "tab")))
	if t == nil { return "", "no such tab", false }
	set_text(&t.title, field_text(params, "title"))
	changed(s)
	return "", "", false
}

@(private = "file")
m_tab_move :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess, t := tab_of(s, u32(field_int(params, "tab")))
	if t == nil { return "", "no such tab", false }
	for x, i in sess.tabs { if x == t { ordered_remove(&sess.tabs, i); break } }
	inject_at(&sess.tabs, clamp(int(field_int(params, "index")), 0, len(sess.tabs)), t)
	changed(s)
	return "", "", false
}

@(private = "file")
m_tab_close :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	_, t := tab_of(s, u32(field_int(params, "tab")))
	if t == nil { return "", "no such tab", false }
	ids := make([dynamic]u32, context.temp_allocator)
	node_panes(t.root, &ids)
	for pid in ids { if p := s.panes[pid]; p != nil { pane_close(p) } }
	return "", "", false
}

@(private = "file")
m_pane_split :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	at := u32(field_int(params, "pane"))
	sess, t := tab_of_pane(s, at)
	if t == nil { return "", "no such pane", false }
	dir := field_text(params, "dir")
	if dir == "" { dir = pane_folder(s.panes[at]) }
	old := s.panes[at]
	size := old != nil ? old.size : Size{cols = 80, rows = 24}
	axis: Axis = field_text(params, "axis") == "down" ? .Down : .Right
	if axis == .Right { size.cols = max(size.cols / 2, 2) } else { size.rows = max(size.rows / 2, 2) }
	p := pane_start(s, dir, field_strings(params, "command"), size)
	if p == nil { return "", "the shell did not start", false }
	ratio := f32(0.5)
	if r, has := field(params, "ratio").(json.Float); has { ratio = f32(r) }
	node_split(t.root, at, p.id, axis, ratio)
	t.active = p.id
	changed(s)
	return ids_json(sess.id, t.id, p.id), "", false
}

@(private = "file")
m_pane_ratio :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	_, t := tab_of(s, u32(field_int(params, "tab")))
	if t == nil { return "", "no such tab", false }
	// (the split by its path from the layout's root: "a" its first part, "b" its second)
	n := t.root
	for step in field_text(params, "path") {
		if n == nil || n.a == nil { return "", "no such split", false }
		n = step == 'a' ? n.a : n.b
	}
	if n == nil || n.a == nil { return "", "no such split", false }
	r := f32(0.5)
	#partial switch x in field(params, "ratio") {
	case json.Float:   r = f32(x)
	case json.Integer: r = f32(x)
	}
	n.ratio = clamp(r, 0.1, 0.9)
	changed(s)
	return "", "", false
}

@(private = "file")
m_pane_focus :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	pane := u32(field_int(params, "pane"))
	sess, t := tab_of_pane(s, pane)
	if t == nil { return "", "no such pane", false }
	t.active, sess.active = pane, t.id
	if p := s.panes[pane]; p != nil {
		sync.lock(&p.lock)
		p.bell = false
		sync.unlock(&p.lock)
	}
	changed(s)
	return "", "", false
}

@(private = "file")
m_pane_close :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	p := s.panes[u32(field_int(params, "pane"))]
	if p == nil { return "", "no such pane", false }
	if p.exited { pane_forget(s, p); changed(s); return "", "", false }
	pane_close(p)
	return "", "", false
}

// The stream of a pane: from `from` if its ring still holds it (a client that lost its link), else its snapshot. Then
// every output, in order. The client's size counts from now.
@(private = "file")
m_pane_attach :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	p := pane_get(s, u32(field_int(params, "pane")))
	if p == nil { return "", "no such pane", false }
	defer pane_release(p)
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	for a in p.attached { if a.client == c { return "", "already attached", false } }
	reply(c, id, fmt.tprintf(`{{"pane":%d,"offset":%d}}`, p.id, p.offset))
	from, has_from := field(params, "from").(json.Integer)
	resumed := false
	if has_from {
		if bytes, ok := ring_from(&p.ring, u64(from)); ok {
			head: [12]u8
			put_u32(head[0:4], p.id)
			put_u64(head[4:12], u64(from))
			enqueue(c, .Output, head[:], bytes)
			resumed = true
		}
	}
	if !resumed { enqueue_snapshot(c, p) }
	append(&p.attached, Attach{client = c, size = size_param(params)})
	if field_int(params, "cols") == 0 { p.attached[len(p.attached) - 1].size = {} }
	pane_fit(p)
	return "", "", true
}

@(private = "file")
m_pane_detach :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	p := pane_get(c.server, u32(field_int(params, "pane")))
	if p == nil { return "", "", false }
	defer pane_release(p)
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	for i := len(p.attached) - 1; i >= 0; i -= 1 { if p.attached[i].client == c { unordered_remove(&p.attached, i) } }
	pane_fit(p)
	return "", "", false
}

@(private = "file")
m_pane_send :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	p := pane_get(c.server, u32(field_int(params, "pane")))
	if p == nil { return "", "no such pane", false }
	defer pane_release(p)
	text := field_text(params, "text")
	if !p.exited { pty_send(p, text) }
	return "", "", false
}

@(private = "file")
m_pane_capture :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	p := pane_get(c.server, u32(field_int(params, "pane")))
	if p == nil { return "", "no such pane", false }
	defer pane_release(p)
	format := vt.Formatter_Format(vt.FORMATTER_FORMAT_PLAIN)
	switch field_text(params, "format") {
	case "vt":   format = vt.FORMATTER_FORMAT_VT
	case "html": format = vt.FORMATTER_FORMAT_HTML
	}
	sync.lock(&p.lock)
	text := capture_text(p, format, context.temp_allocator)
	sync.unlock(&p.lock)
	return fmt.tprintf(`{{"pane":%d,"text":%s}}`, p.id, json_quote(text)), "", false
}

// A command in a new tab of `session` (or a new session). With wait, the reply comes at its end.
@(private = "file")
m_pane_run :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	command := field_strings(params, "command")
	if len(command) == 0 { return "", "no command", false }
	wait, keep := field_bool(params, "wait"), field_bool(params, "keep")
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sess := session_of(s, u32(field_int(params, "session")))
	p: ^Pane
	tab: ^Tab
	if sess == nil {
		sess, tab, p = session_add(s, "", field_text(params, "dir"), command, {cols = 120, rows = 40})
		if p != nil { p.keep = keep || wait }
	} else {
		p = pane_start(s, field_text(params, "dir", sess.dir), command, {cols = 120, rows = 40}, keep || wait)
		if p != nil {
			tab = new(Tab)
			tab.id = next_id(s)
			tab.root = node_leaf(p.id)
			tab.active = p.id
			append(&sess.tabs, tab)
			sess.active = tab.id
			changed(s)
		}
	}
	if p == nil { return "", "the command did not start", false }
	if wait {
		sync.lock(&p.lock)
		if p.exited {
			sync.unlock(&p.lock)
			return fmt.tprintf(`{{"pane":%d,"exit_code":%d}}`, p.id, p.exit_code), "", false
		}
		append(&p.waiters, Waiter{client = c, id = id, capture = field_bool(params, "capture")})
		sync.unlock(&p.lock)
		return "", "", true
	}
	return ids_json(sess.id, tab.id, p.id), "", false
}

@(private = "file")
m_theme_set :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	t := &s.theme
	was_dark, was_set := t.dark, t.set
	t.set = true
	t.background = u32(field_int(params, "background"))
	t.foreground = u32(field_int(params, "foreground", 0xffffff))
	t.cursor = u32(field_int(params, "cursor", i64(t.foreground)))
	t.dark = field_bool(params, "dark", true)
	if arr, has := field(params, "palette").(json.Array); has {
		for x, i in arr {
			if i >= 256 { break }
			if n, ok := x.(json.Integer); ok { t.palette[i] = u32(n) }
		}
	}
	// (mode 2031: a program that asked is told at once that the window went light or dark)
	scheme_moved := was_set && was_dark != t.dark
	report: [32]u8
	n: uint
	if scheme_moved { vt.color_scheme_report_encode(vt.Color_Scheme(t.dark ? vt.COLOR_SCHEME_DARK : vt.COLOR_SCHEME_LIGHT), &report[0], len(report), &n) }
	for _, p in s.panes {
		sync.lock(&p.lock)
		pane_colors(p, t)
		if scheme_moved && n > 0 && vt.mode_is(p.term, vt.MODE_REPORT_COLOR_SCHEME) { pty.write(p.pty, report[:n]) }
		sync.unlock(&p.lock)
	}
	return "", "", false
}

@(private = "file")
m_resume_rules :: proc(c: ^Client_Conn, id: i64, params: json.Value) -> (string, string, bool) {
	s := c.server
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	for x in s.trust { delete(x) }
	clear(&s.trust)
	for x in field_strings(params, "programs") { append(&s.trust, strings.clone(x)) }
	sync.atomic_store(&s.saved_dirty, true)
	return "", "", false
}
