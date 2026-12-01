package ardoise

// The window's copy of Rex's session/window/layout/block model, parsed into one arena and swapped whole
// (connection.odin). Each Rex UUID string ("session:...", "window:...", "block:...") is kept as `rex_id` for RPCs,
// alongside a deterministic non-zero u32 `id` for fast UI keys, focus tracking and pane lookup.

import "core:encoding/json"
import "core:hash"
import "core:mem/virtual"
import "core:strings"

Axis_M :: enum u8 { Right, Down }

Node_M :: struct {
	pane:     u32,        // a leaf's (0: a split)
	split_id: string,
	axis:     Axis_M,
	ratio:    f32,
	a, b:     ^Node_M,
}

Pane_M :: struct {
	id:          u32,
	rex_id:      string,
	session_id:  string,
	title, pwd, dir, program: string,
	cols, rows:  int,
	progress:    int,     // -1 none, -2 indeterminate
	progress_error, bell, exited: bool,
	last_exit, exit_code: int,
	status:      string,  // idle, working, done, blocked, error ("": none)
	status_kind, status_message, status_title, status_app: string,
}

Tab_M :: struct {
	id:     u32,
	rex_id: string,
	title:  string,
	active: u32,
	layout: ^Node_M,
	panes:  []Pane_M,
}

Session_M :: struct {
	id:     u32,
	rex_id: string,
	name, dir: string,
	group:  string,
	active: u32,
	tabs:   []Tab_M,
	host:   string,
}

Model :: struct {
	arena:    virtual.Arena,
	sessions: []Session_M,
	serial:   u64,
}

Rex_Session_Entry :: struct {
	rex_id: string,
	label:  string,
}

// Deterministic non-zero u32 ID from a Rex string ID.
rex_id_u32 :: proc(s: string) -> u32 {
	if s == "" { return 0 }
	h := hash.fnv32a(transmute([]u8)s)
	return h != 0 ? h : 1
}

// Builds a new Model from Rex's session list and per-session raw `session.view` JSON objects.
model_from_rex :: proc(list: []Rex_Session_Entry, views: map[string]string, live: map[string]^Pane_Live, host: string) -> ^Model {
	m := new(Model)
	if virtual.arena_init_growing(&m.arena) != nil { free(m); return nil }
	context.allocator = virtual.arena_allocator(&m.arena)
	out := make([]Session_M, len(list))
	for entry, i in list {
		s := &out[i]
		s.rex_id = strings.clone(entry.rex_id)
		s.id = rex_id_u32(entry.rex_id)
		s.name = strings.clone(entry.label)
		s.host = strings.clone(host)
		if raw_view, has := views[entry.rex_id]; has && raw_view != "" {
			if vv, err := json.parse_string(raw_view, parse_integers = true, allocator = context.temp_allocator); err == nil {
				if lbl := json_text(vv, "label"); lbl != "" { s.name = strings.clone(lbl) }
				s.active = rex_id_u32(json_text(vv, "active_window_id"))
				wins, _ := json_field(vv, "windows").(json.Array)
				s.tabs = make([]Tab_M, len(wins))
				for wv, wi in wins {
					t := &s.tabs[wi]
					w_rex := json_text(wv, "window_id")
					t.rex_id = strings.clone(w_rex)
					t.id = rex_id_u32(w_rex)
					t.title = strings.clone(json_text(wv, "label"))
					t.active = rex_id_u32(json_text(wv, "focused_block_id"))
					layers, _ := json_field(wv, "layers").(json.Array)
					// Use the tiled layer (kind == "tiled", or first layer)
					for lv in layers {
						kind := json_text(lv, "kind")
						if kind != "tiled" && len(layers) > 1 { continue }
						t.layout = rex_node_parse(json_field(lv, "layout"))
						blocks, _ := json_field(lv, "blocks").(json.Array)
						panes := make([dynamic]Pane_M, 0, len(blocks))
						for bv in blocks {
							bid := json_text(bv, "block_id")
							if bid == "" { continue }
							p := Pane_M{
								id         = rex_id_u32(bid),
								rex_id     = strings.clone(bid),
								session_id = s.rex_id,
								title      = strings.clone(json_text(bv, "label")),
								cols       = 80,
								rows       = 24,
								progress   = -1,
								last_exit  = -1,
							}
							pane_live_copy(&p, live[bid])
							append(&panes, p)
						}
						t.panes = panes[:]
						if t.active == 0 && len(t.panes) > 0 { t.active = t.panes[0].id }
						break
					}
				}
				if s.active == 0 && len(s.tabs) > 0 { s.active = s.tabs[0].id }
			}
		}
	}
	m.sessions = out
	return m
}

@(private = "file")
rex_node_parse :: proc(v: json.Value) -> ^Node_M {
	if v == nil { return nil }
	n := new(Node_M)
	if sp := json_field(v, "split"); sp != nil {
		dir := json_text(sp, "direction")
		n.split_id = strings.clone(json_text(sp, "split_id"))
		n.axis = dir == "vertical" ? .Down : .Right
		n.ratio = clamp(f32(json_float(sp, "ratio", 0.5)), 0.05, 0.95)
		n.a = rex_node_parse(json_field(sp, "before"))
		n.b = rex_node_parse(json_field(sp, "after"))
		return n
	}
	bid := json_text(v, "block_id")
	if bid == "" { return nil }
	n.pane = rex_id_u32(bid)
	return n
}

model_free :: proc(m: ^Model) {
	if m == nil { return }
	virtual.arena_destroy(&m.arena)
	free(m)
}

model_session :: proc(m: ^Model, id: u32) -> ^Session_M {
	if m == nil { return nil }
	for &s in m.sessions { if s.id == id { return &s } }
	return nil
}

model_session_by_rex :: proc(m: ^Model, rex_id: string) -> ^Session_M {
	if m == nil || rex_id == "" { return nil }
	for &s in m.sessions { if s.rex_id == rex_id { return &s } }
	return nil
}

session_tab :: proc(s: ^Session_M, id: u32) -> ^Tab_M {
	if s == nil { return nil }
	for &t in s.tabs { if t.id == id { return &t } }
	return nil
}

tab_pane :: proc(t: ^Tab_M, id: u32) -> ^Pane_M {
	if t == nil { return nil }
	for &p in t.panes { if p.id == id { return &p } }
	return nil
}

// The panes of a layout, left to right and top to bottom.
node_panes_m :: proc(n: ^Node_M, out: ^[dynamic]u32) {
	if n == nil { return }
	if n.a == nil { if n.pane != 0 { append(out, n.pane) }; return }
	node_panes_m(n.a, out)
	node_panes_m(n.b, out)
}

node_first_pane :: proc(n: ^Node_M) -> u32 {
	if n == nil { return 0 }
	if n.a == nil { return n.pane }
	if id := node_first_pane(n.a); id != 0 { return id }
	return node_first_pane(n.b)
}

// A tab's title: the window's label if the person set one, else what its active pane says: the title its program set,
// the program in the foreground, the folder; else "Shell".
tab_label :: proc(t: ^Tab_M) -> string {
	if t.title != "" && !strings.has_prefix(t.title, "Window ") { return t.title }
	p := tab_pane(t, t.active)
	if p == nil && len(t.panes) > 0 { p = &t.panes[0] }
	if p != nil {
		if p.title != "" && p.title != "shell" { return p.title }
		if p.program != "" { return p.program }
		dir := p.pwd != "" ? p.pwd : p.dir
		if dir != "" {
			base := dir[strings.last_index_any(dir, "/\\") + 1:]
			if base != "" { return base }
		}
		if p.title != "" { return p.title }
	}
	return t.title != "" ? t.title : "Shell"
}

////////////////////////////////
// JSON helpers

json_field :: proc(v: json.Value, key: string) -> json.Value {
	obj, is := v.(json.Object)
	if !is { return nil }
	return obj[key]
}

json_int :: proc(v: json.Value, key: string, default: i64 = 0) -> i64 {
	#partial switch x in json_field(v, key) {
	case json.Integer: return x
	case json.Float:   return i64(x)
	}
	return default
}

json_float :: proc(v: json.Value, key: string, default: f64 = 0) -> f64 {
	#partial switch x in json_field(v, key) {
	case json.Integer: return f64(x)
	case json.Float:   return x
	}
	return default
}

json_text :: proc(v: json.Value, key: string, default := "") -> string {
	if x, is := json_field(v, key).(json.String); is { return x }
	return default
}

json_bool :: proc(v: json.Value, key: string, default := false) -> bool {
	if x, is := json_field(v, key).(json.Boolean); is { return x }
	return default
}
