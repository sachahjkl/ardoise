package ardoise

// The window's copy of the server's model: the sessions' event, parsed on the connection's reader into one arena and
// swapped whole (connection.odin). The interface reads it under the connection's lock for the few things a frame needs,
// or keeps the pointer it was given until the next swap (models are freed on the interface's thread: model_drop).

import "core:encoding/json"
import "core:mem/virtual"
import "core:strings"

Axis_M :: enum u8 { Right, Down }

Node_M :: struct {
	pane:  u32,        // a leaf's (0: a split)
	axis:  Axis_M,
	ratio: f32,
	a, b:  ^Node_M,
}

Pane_M :: struct {
	id:          u32,
	title, pwd, dir, program: string,
	cols, rows:  int,
	progress:    int,     // -1 none, -2 indeterminate
	progress_error, bell, exited: bool,
	last_exit, exit_code: int,
	status:      string,  // OSC 7501: idle, working, done, blocked, error ("": none)
	status_kind, status_message, status_title, status_app: string,
	resume:      []string,
}

Tab_M :: struct {
	id:     u32,
	title:  string,
	active: u32,
	layout: ^Node_M,
	panes:  []Pane_M,
}

Session_M :: struct {
	id:     u32,
	name, dir: string,
	group:  string,   // the program whose session it is ("": the person's; "tower")
	active: u32,
	tabs:   []Tab_M,
	host:   string,   // the computer it lives on ("": this one)
}

Model :: struct {
	arena:    virtual.Arena,
	sessions: []Session_M,
	serial:   u64,
}

// The sessions' event's data parsed into a new model (nil: not one).
model_parse :: proc(data: json.Value, host: string) -> ^Model {
	m := new(Model)
	if virtual.arena_init_growing(&m.arena) != nil { free(m); return nil }
	context.allocator = virtual.arena_allocator(&m.arena)
	sessions, _ := json_field(data, "sessions").(json.Array)
	out := make([]Session_M, len(sessions))
	for sv, i in sessions {
		s := &out[i]
		s.id, s.active = u32(json_int(sv, "id")), u32(json_int(sv, "active"))
		s.name, s.dir = strings.clone(json_text(sv, "name")), strings.clone(json_text(sv, "dir"))
		s.group = strings.clone(json_text(sv, "group"))
		s.host = strings.clone(host)
		tabs, _ := json_field(sv, "tabs").(json.Array)
		s.tabs = make([]Tab_M, len(tabs))
		for tv, ti in tabs {
			t := &s.tabs[ti]
			t.id, t.active = u32(json_int(tv, "id")), u32(json_int(tv, "active"))
			t.title = strings.clone(json_text(tv, "title"))
			t.layout = node_parse(json_field(tv, "layout"))
			panes, _ := json_field(tv, "panes").(json.Array)
			t.panes = make([]Pane_M, len(panes))
			for pv, pi in panes {
				p := &t.panes[pi]
				p.id = u32(json_int(pv, "id"))
				p.title, p.pwd, p.dir, p.program = strings.clone(json_text(pv, "title")), strings.clone(json_text(pv, "pwd")), strings.clone(json_text(pv, "dir")), strings.clone(json_text(pv, "program"))
				p.cols, p.rows = int(json_int(pv, "cols")), int(json_int(pv, "rows"))
				p.progress, p.last_exit, p.exit_code = int(json_int(pv, "progress", -1)), int(json_int(pv, "last_exit", -1)), int(json_int(pv, "exit_code"))
				p.progress_error, p.bell, p.exited = json_bool(pv, "progress_error"), json_bool(pv, "bell"), json_bool(pv, "exited")
				if st := json_field(pv, "status"); st != nil {
					p.status, p.status_kind = strings.clone(json_text(st, "state")), strings.clone(json_text(st, "kind"))
					p.status_message, p.status_title, p.status_app = strings.clone(json_text(st, "message")), strings.clone(json_text(st, "title")), strings.clone(json_text(st, "app"))
				}
				if r, has := json_field(pv, "resume").(json.Array); has {
					p.resume = make([]string, len(r))
					for x, k in r { if s, ok := x.(json.String); ok { p.resume[k] = strings.clone(s) } }
				}
			}
		}
	}
	m.sessions = out
	return m
}

@(private = "file")
node_parse :: proc(v: json.Value) -> ^Node_M {
	if v == nil { return nil }
	n := new(Node_M)
	if split := json_text(v, "split"); split != "" {
		n.axis = split == "down" ? .Down : .Right
		n.ratio = f32(json_float(v, "ratio", 0.5))
		n.a, n.b = node_parse(json_field(v, "a")), node_parse(json_field(v, "b"))
		return n
	}
	n.pane = u32(json_int(v, "pane"))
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
	if n.a == nil { append(out, n.pane); return }
	node_panes_m(n.a, out)
	node_panes_m(n.b, out)
}

// A tab's title: the person's, else its active pane's program's title, else its folder's name.
tab_label :: proc(t: ^Tab_M) -> string {
	if t.title != "" { return t.title }
	p := tab_pane(t, t.active)
	if p == nil && len(t.panes) > 0 { p = &t.panes[0] }
	if p == nil { return "" }
	if p.title != "" { return p.title }
	dir := p.pwd != "" ? p.pwd : p.dir
	base := dir[strings.last_index_any(dir, "/\\") + 1:]
	if p.program != "" && base != "" { return strings.concatenate({p.program, " · ", base}, context.temp_allocator) }
	return base != "" ? base : p.program
}

////////////////////////////////
// JSON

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
