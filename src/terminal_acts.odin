package ardoise

// What the person does to the sessions, tabs and panes: requests to the server, whose next model shows the change. A
// pane the server makes for a key (a new tab, a split) takes the keyboard when it comes (App.focus_asked).

import "base:runtime"
import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import i18n "gt:i18n"
import "gt:platform"
import "gt:ui"
import termview "termview"

shown_session :: proc(app: ^App) -> ^Session_M { return model_session(app.model, app.session) }

shown_tab :: proc(app: ^App) -> ^Tab_M {
	s := shown_session(app)
	if s == nil { return nil }
	return session_tab(s, s.active)
}

// The pane with the keyboard, in the window (nil: none).
focused_pane :: proc(app: ^App) -> ^Pane_View { return pane_view_of(app, app.focus) }

pane_view_of :: proc(app: ^App, id: u32) -> ^Pane_View {
	if app.conn == nil || id == 0 { return nil }
	sync.lock(&app.conn.lock)
	defer sync.unlock(&app.conn.lock)
	return app.conn.panes[id]
}

// (the reply of a request that made a pane: it takes the keyboard when the model brings it)
@(private = "file")
pane_made :: proc(user: rawptr, result: string, why: string) {
	app := (^App)(user)
	if why != "" { return }
	v, err := json.parse_string(result, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }
	pane := u32(json_int(v, "pane"))
	session := u32(json_int(v, "session"))
	Made :: struct { app: ^App, pane, session: u32 }
	m := new(Made, runtime.heap_allocator())
	m^ = {app, pane, session}
	ui.post(&app.main.state, proc(data: rawptr, _: u64) {
		m := (^Made)(data)
		defer free(m, runtime.heap_allocator())
		m.app.focus_asked = m.pane
		if m.session != 0 { m.app.session = m.session }
	}, m)
}

// The grid a new pane asks first: the focused pane's, else the estimate.
@(private = "file")
size_params :: proc(app: ^App) -> string {
	cols, rows := 100, 30
	if pv := focused_pane(app); pv != nil { cols, rows = pv.view.cols, pv.view.rows }
	return fmt.tprintf(`"cols":%d,"rows":%d`, cols, rows)
}

session_new :: proc(app: ^App, name: string) {
	conn_call(app.conn, "session.new", fmt.tprintf(`{{"name":%s,%s}}`, json_quoted(name), size_params(app)), pane_made, app)
}

session_show :: proc(app: ^App, id: u32) {
	if model_session(app.model, id) == nil { return }
	app.session = id
	app.focus = 0
	host_settle(app)
}

tab_new :: proc(app: ^App) {
	s := shown_session(app)
	if s == nil { session_new(app, ""); return }
	conn_call(app.conn, "tab.new", fmt.tprintf(`{{"session":%d,%s}}`, s.id, size_params(app)), pane_made, app)
}

tab_select :: proc(app: ^App, tab: u32) {
	s := shown_session(app)
	if s == nil { return }
	s.active = tab   // (shown at once; the server's model says it again)
	if t := session_tab(s, tab); t != nil { app.focus = t.active }
	conn_call(app.conn, "session.select", fmt.tprintf(`{{"session":%d,"tab":%d}}`, s.id, tab))
}

tab_step :: proc(app: ^App, by: int) {
	s := shown_session(app)
	if s == nil || len(s.tabs) < 2 { return }
	at := 0
	for t, i in s.tabs { if t.id == s.active { at = i } }
	tab_select(app, s.tabs[((at + by) % len(s.tabs) + len(s.tabs)) % len(s.tabs)].id)
}

pane_split :: proc(app: ^App, axis: string) {
	pv := focused_pane(app)
	if pv == nil { return }
	conn_call(app.conn, "pane.split", fmt.tprintf(`{{"pane":%d,"axis":%s}}`, pv.id, json_quoted(axis)), pane_made, app)
}

// The pane takes the keyboard (the server keeps it as its tab's active one).
pane_focus :: proc(app: ^App, id: u32) {
	if app.focus == id { return }
	app.focus = id
	conn_call(app.conn, "pane.focus", fmt.tprintf(`{{"pane":%d}}`, id))
}

// The nearest pane in a direction, by the panes' rectangles of the last frame.
focus_move :: proc(app: ^App, dir: [2]int) {
	from := focused_pane(app)
	t := shown_tab(app)
	if from == nil || t == nil { return }
	a := from.view.rect
	ca := (a.min + a.max) * 0.5
	best: u32
	best_d := f32(1e9)
	ids := make([dynamic]u32, context.temp_allocator)
	node_panes_m(t.layout, &ids)
	for id in ids {
		pv := pane_view_of(app, id)
		if pv == nil || pv == from { continue }
		b := pv.view.rect
		cb := (b.min + b.max) * 0.5
		d := cb - ca
		ahead := dir.x != 0 ? d.x * f32(dir.x) > 1 : d.y * f32(dir.y) > 1
		if !ahead { continue }
		dist := abs(d.x) + abs(d.y)
		if dist < best_d { best, best_d = id, dist }
	}
	if best != 0 { pane_focus(app, best) }
}

// The previous or next command of the pane (the rows its shell marked with OSC 133).
prompt_jump :: proc(app: ^App, by: int) {
	pv := focused_pane(app)
	if pv == nil { return }
	termview.screen_prompt_jump(&pv.screen, by)
	host_settle(app)
}

copy_selection :: proc(app: ^App) {
	pv := focused_pane(app)
	if pv == nil { return }
	text := termview.selection_text(&pv.view, context.temp_allocator)
	if text == "" { return }
	platform.set_clipboard(app.main.win, text)
	ui.announce(&app.announcer, .Good, i18n.tr("Copied"))
}

// The clipboard is read (asked: its answer comes as an event, input.odin), then typed into the pane.
paste_ask :: proc(app: ^App) {
	pv := focused_pane(app)
	if pv == nil { return }
	app.clip_pane = pv.id
	app.clip_id = platform.clipboard_request(app.main.win, .Text)
}

select_all_of :: proc(pv: ^Pane_View) { termview.select_all(&pv.view) }

Rename_What :: enum u8 { Session, Tab }

RENAME_PROMPT :: "ardoise_rename"
LINK_CONFIRM  :: "ardoise_link"

// The name of the session or of the tab, typed in the toolkit's prompt (its answer: rename_follow).
rename_ask :: proc(app: ^App, what: Rename_What) {
	app.rename = what
	current := ""
	title := i18n.tr("Rename the session")
	switch what {
	case .Session: if s := shown_session(app); s != nil { current = s.name }
	case .Tab:
		title = i18n.tr("Rename the tab")
		if t := shown_tab(app); t != nil { current = t.title }
	}
	ui.line_edit_set(&app.rename_field, current)
	ui.line_edit_select_all(&app.rename_field)
	ui.prompt_open(RENAME_PROMPT, &app.rename_field, {title = title, note = what == .Tab ? i18n.tr("Empty: the name of what runs in it.") : "", act = i18n.tr("Rename")})
}

// At each build: the prompt's answer, and the link's.
dialogs_follow :: proc(app: ^App) {
	if ui.prompt_answer(RENAME_PROMPT) == .Confirmed {
		name := strings.trim_space(ui.line_edit_string(&app.rename_field))
		switch app.rename {
		case .Session: if s := shown_session(app); s != nil && name != "" { conn_call(app.conn, "session.rename", fmt.tprintf(`{{"session":%d,"name":%s}}`, s.id, json_quoted(name))) }
		case .Tab:     if t := shown_tab(app); t != nil { conn_call(app.conn, "tab.rename", fmt.tprintf(`{{"tab":%d,"title":%s}}`, t.id, json_quoted(name))) }
		}
	}
	if ui.confirm_answer(LINK_CONFIRM) == .Confirmed && app.link_asked != "" { launch(app, .Url, app.link_asked) }
}

// A link that is not a web page: asked first, its address shown as it is.
link_ask :: proc(app: ^App, uri: string) {
	delete(app.link_asked, runtime.heap_allocator())
	app.link_asked = strings.clone(uri, runtime.heap_allocator())
	ui.confirm_open(LINK_CONFIRM, {title = i18n.tr("Open this link?"), note = i18n.tr("It is not a web page: a program of this computer opens it."), lines = {uri}, act = i18n.tr("Open"), act_intent = .Primary})
}

json_quoted :: proc(s: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	strings.write_byte(&b, '"')
	for i := 0; i < len(s); i += 1 {
		c := s[i]
		switch c {
		case '"':  strings.write_string(&b, "\\\"")
		case '\\': strings.write_string(&b, "\\\\")
		case:
			if c < 0x20 { fmt.sbprintf(&b, "\\u%04x", c) } else { strings.write_byte(&b, c) }
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

host_settle :: proc(app: ^App) { ui.wake_within(&app.main.state, 0) }

fmt_heap :: proc(format: string, args: ..any) -> string { return fmt.aprintf(format, ..args, allocator = runtime.heap_allocator()) }
