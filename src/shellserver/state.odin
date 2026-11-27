package shellserver

// The model on disk (state.json in the state folder, the account's alone): the sessions, their tabs and layouts, each
// pane's folder and title and the resume command it reported. Written by the broadcaster a second after a change and at
// the end; read at the start (restore): each pane comes back as a shell in its folder, and a resume command trusted by a
// rule is typed into it.

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"

STATE_VERSION :: 1

// Under the server's lock.
state_save :: proc(s: ^Server) {
	if s.opts.state_dir == "" { return }
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, `{{"version":%d,"trust":[`, STATE_VERSION)
	for t, i in s.trust { if i > 0 { strings.write_byte(&b, ',') }; json_quote_into(&b, t) }
	strings.write_string(&b, `],"sessions":[`)
	for sess, si in s.sessions {
		if si > 0 { strings.write_byte(&b, ',') }
		active := 0
		for t, i in sess.tabs { if t.id == sess.active { active = i } }
		fmt.sbprintf(&b, `{{"name":%s,"dir":%s,"group":%s,"active":%d,"tabs":[`, json_quote(sess.name), json_quote(sess.dir), json_quote(sess.group), active)
		for t, ti in sess.tabs {
			if ti > 0 { strings.write_byte(&b, ',') }
			ids := make([dynamic]u32, context.temp_allocator)
			node_panes(t.root, &ids)
			fmt.sbprintf(&b, `{{"title":%s,"layout":`, json_quote(t.title))
			layout_save(&b, t.root, ids[:])
			strings.write_string(&b, `,"panes":[`)
			for id, pi in ids {
				if pi > 0 { strings.write_byte(&b, ',') }
				p := s.panes[id]
				if p == nil { strings.write_string(&b, "{}"); continue }
				sync.lock(&p.lock)
				fmt.sbprintf(&b, `{{"dir":%s,"title":%s,"active":%v`, json_quote(p.pwd != "" ? p.pwd : p.dir), json_quote(p.title), t.active == id)
				if p.resume.argv != nil {
					strings.write_string(&b, `,"resume":{"argv":[`)
					for a, i in p.resume.argv { if i > 0 { strings.write_byte(&b, ',') }; json_quote_into(&b, a) }
					fmt.sbprintf(&b, `],"cwd":%s}}`, json_quote(p.resume.cwd))
				}
				strings.write_byte(&b, '}')
				sync.unlock(&p.lock)
			}
			strings.write_string(&b, "]}")
		}
		strings.write_string(&b, "]}")
	}
	strings.write_string(&b, "]}")
	make_private_dir(s.opts.state_dir)
	path := strings.concatenate({s.opts.state_dir, "/", STATE_FILE}, context.temp_allocator)
	tmp := strings.concatenate({path, ".new"}, context.temp_allocator)
	if os.write_entire_file(tmp, transmute([]u8)strings.to_string(b)) == nil {
		when ODIN_OS != .Windows { _ = os.chmod(tmp, {.Read_User, .Write_User}) }
		_ = os.rename(tmp, path)
	}
}

// (a pane by its index in the tab's list)
@(private = "file")
layout_save :: proc(b: ^strings.Builder, n: ^Node, ids: []u32) {
	if n == nil { strings.write_string(b, "null"); return }
	if n.a == nil {
		for id, i in ids { if id == n.pane { fmt.sbprintf(b, `{{"pane":%d}}`, i) } }
		return
	}
	fmt.sbprintf(b, `{{"split":%s,"ratio":%.4f,"a":`, n.axis == .Right ? `"right"` : `"down"`, n.ratio)
	layout_save(b, n.a, ids)
	strings.write_string(b, `,"b":`)
	layout_save(b, n.b, ids)
	strings.write_byte(b, '}')
}

// The sessions of the state file, brought back. Under the server's lock.
state_load :: proc(s: ^Server) {
	if s.opts.state_dir == "" { return }
	path := strings.concatenate({s.opts.state_dir, "/", STATE_FILE}, context.temp_allocator)
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil { return }
	v, perr := json.parse(data, parse_integers = true, allocator = context.temp_allocator)
	if perr != nil { return }
	for x in field_strings(v, "trust") { append(&s.trust, strings.clone(x)) }
	sessions, _ := field(v, "sessions").(json.Array)
	for sv in sessions {
		sess := new(Session)
		sess.id = next_id(s)
		sess.name = strings.clone(field_text(sv, "name"))
		sess.dir = strings.clone(field_text(sv, "dir"))
		sess.group = strings.clone(field_text(sv, "group"))
		tabs, _ := field(sv, "tabs").(json.Array)
		active := int(field_int(sv, "active"))
		for tv, ti in tabs {
			panes, _ := field(tv, "panes").(json.Array)
			ids := make([dynamic]u32, context.temp_allocator)
			t := new(Tab)
			t.id = next_id(s)
			t.title = strings.clone(field_text(tv, "title"))
			for pv in panes {
				p := pane_start(s, field_text(pv, "dir"), nil, {cols = 80, rows = 24})
				append(&ids, p != nil ? p.id : 0)
				if p == nil { continue }
				if field_bool(pv, "active") { t.active = p.id }
				if rv := field(pv, "resume"); rv != nil {
					r := Resume_Record{argv = field_strings(rv, "argv"), cwd = field_text(rv, "cwd")}
					if resume_trusted(s, &r) {
						line := resume_command_line(r.argv, context.temp_allocator)
						if r.cwd != "" { line = fmt.tprintf("cd %s && %s", resume_command_line({r.cwd}, context.temp_allocator), line) }
						pty_send(p, strings.concatenate({line, "\r"}, context.temp_allocator))
					}
				}
			}
			t.root = layout_load(field(tv, "layout"), ids[:])
			if t.root == nil { tab_free(t); continue }
			if t.active == 0 {
				first := make([dynamic]u32, context.temp_allocator)
				node_panes(t.root, &first)
				t.active = first[0]
			}
			append(&sess.tabs, t)
			if ti == active { sess.active = t.id }
		}
		if len(sess.tabs) == 0 { session_free(sess); continue }
		if sess.active == 0 { sess.active = sess.tabs[0].id }
		append(&s.sessions, sess)
	}
}

@(private = "file")
layout_load :: proc(v: json.Value, ids: []u32) -> ^Node {
	if v == nil { return nil }
	if split := field_text(v, "split"); split != "" {
		a, b := layout_load(field(v, "a"), ids), layout_load(field(v, "b"), ids)
		if a == nil { return b }
		if b == nil { return a }
		n := new(Node)
		n.axis = split == "down" ? .Down : .Right
		n.ratio = 0.5
		#partial switch r in field(v, "ratio") {
		case json.Float:   n.ratio = clamp(f32(r), 0.1, 0.9)
		case json.Integer: n.ratio = clamp(f32(r), 0.1, 0.9)
		}
		n.a, n.b = a, b
		return n
	}
	i := int(field_int(v, "pane", -1))
	if i < 0 || i >= len(ids) || ids[i] == 0 { return nil }
	return node_leaf(ids[i])
}
