package ardoise

// What the person does to sessions, tabs (Rex windows) and panes (Rex blocks): calls Rex control RPCs; Rex pushes
// session_view_changed / session_created / session_label_changed back to connection.odin.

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

focused_pane :: proc(app: ^App) -> ^Pane_View { return pane_view_of(app, app.focus) }

pane_view_of :: proc(app: ^App, id: u32) -> ^Pane_View {
	if app.conn == nil || id == 0 { return nil }
	sync.lock(&app.conn.lock)
	defer sync.unlock(&app.conn.lock)
	return app.conn.panes[id]
}

@(private = "file")
focus_post :: proc(app: ^App, session_rex_id, block_rex_id: string) {
	Made :: struct { app: ^App, sid, bid: u32 }
	m := new(Made, runtime.heap_allocator())
	m^ = {app, rex_id_u32(session_rex_id), rex_id_u32(block_rex_id)}
	ui.post(&app.main.state, proc(data: rawptr, _: u64) {
		m := (^Made)(data)
		defer free(m, runtime.heap_allocator())
		if m.bid != 0 { m.app.focus_asked = m.bid }
		if m.sid != 0 { m.app.session = m.sid }
	}, m)
}

// A call the person asked for that the server refused: its message in the status, on the interface's thread.
refused_post :: proc(app: ^App, em: string) {
	Refused :: struct { app: ^App, msg: string }
	r := new(Refused, runtime.heap_allocator())
	r^ = {app, strings.clone(em, runtime.heap_allocator())}
	ui.post(&app.main.state, proc(data: rawptr, _: u64) {
		r := (^Refused)(data)
		defer { delete(r.msg, runtime.heap_allocator()); free(r, runtime.heap_allocator()) }
		say(r.app, i18n.tr("The server refused: %s"), r.msg)
	}, r)
}

// The reply of a call the person asked for: a refusal is said.
refused_reply :: proc(user: rawptr, _res, ec, em: string) {
	if ec != "" { refused_post((^App)(user), em != "" ? em : ec) }
}

session_new :: proc(app: ^App, name: string) {
	lbl := name != "" ? fmt.tprintf(`"label":%s,`, json_quoted(name)) : ""
	payload := fmt.tprintf(`{{%s"initial_windows":[{{"layout":{{"block":{{"flavor":"com.superlogical.terminal.shell"}}}}}}]}}`, lbl)
	conn_call_safe(app.conn, "session.create", payload, proc(user: rawptr, res, ec, em: string) {
		app := (^App)(user)
		if ec != "" { refused_post(app, em != "" ? em : ec); return }
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		sid := json_text(v, "session_id")
		bid := ""
		if wins, ok := json_field(v, "initial_windows").(json.Array); ok && len(wins) > 0 {
			if bids, bok := json_field(wins[0], "block_ids").(json.Array); bok && len(bids) > 0 {
				if bs, sok := bids[0].(json.String); sok { bid = bs }
			}
		}
		if sid != "" {
			conn_attach_session(app.conn, sid)
			focus_post(app, sid, bid)
		}
	}, app)
}

session_show :: proc(app: ^App, id: u32) {
	s := model_session(app.model, id)
	if s == nil { return }
	app.session = id
	app.focus = 0
	if len(s.tabs) == 0 {
		conn_attach_session(app.conn, s.rex_id)
	}
	host_settle(app)
}

session_kill :: proc(app: ^App) {
	s := shown_session(app)
	if s == nil { return }
	conn_call(app.conn, "session.destroy", fmt.tprintf(`{{"session_id":%s}}`, json_quoted(s.rex_id)), refused_reply, app)
}

tab_new :: proc(app: ^App) {
	s := shown_session(app)
	if s == nil { session_new(app, ""); return }
	payload := fmt.tprintf(`{{"session_id":%s,"focus":true,"layout":{{"block":{{"flavor":"com.superlogical.terminal.shell"}}}}}}`, json_quoted(s.rex_id))
	conn_call_safe(app.conn, "session.new_window", payload, proc(user: rawptr, res, ec, em: string) {
		app := (^App)(user)
		if ec != "" { refused_post(app, em != "" ? em : ec); return }
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		if bids, ok := json_field(v, "block_ids").(json.Array); ok && len(bids) > 0 {
			if bs, sok := bids[0].(json.String); sok { focus_post(app, "", bs) }
		}
	}, app)
}

tab_close :: proc(app: ^App) {
	s := shown_session(app)
	t := shown_tab(app)
	if s == nil || t == nil { return }
	conn_call(app.conn, "session.close_window", fmt.tprintf(`{{"session_id":%s,"window_id":%s}}`, json_quoted(s.rex_id), json_quoted(t.rex_id)), refused_reply, app)
}

tab_close_id :: proc(app: ^App, tab_rex_id: string) {
	s := shown_session(app)
	if s == nil || tab_rex_id == "" { return }
	conn_call(app.conn, "session.close_window", fmt.tprintf(`{{"session_id":%s,"window_id":%s}}`, json_quoted(s.rex_id), json_quoted(tab_rex_id)), refused_reply, app)
}

tab_select :: proc(app: ^App, tab: u32) {
	s := shown_session(app)
	if s == nil { return }
	t := session_tab(s, tab)
	if t == nil { return }
	s.active = tab
	app.focus = t.active
	conn_call(app.conn, "session.focus_window", fmt.tprintf(`{{"session_id":%s,"window_id":%s}}`, json_quoted(s.rex_id), json_quoted(t.rex_id)), refused_reply, app)
}

tab_step :: proc(app: ^App, by: int) {
	s := shown_session(app)
	if s == nil || len(s.tabs) < 2 { return }
	at := 0
	for t, i in s.tabs { if t.id == s.active { at = i } }
	tab_select(app, s.tabs[((at + by) % len(s.tabs) + len(s.tabs)) % len(s.tabs)].id)
}

pane_split :: proc(app: ^App, axis: string) {
	s := shown_session(app)
	pv := focused_pane(app)
	if s == nil || pv == nil { return }
	dir := axis == "down" ? "vertical" : "horizontal"
	payload := fmt.tprintf(
		`{{"session_id":%s,"anchor_id":%s,"direction":%s,"side":"after","focus":true,"layout":{{"block":{{"flavor":"com.superlogical.terminal.shell"}}}}}}`,
		json_quoted(s.rex_id), json_quoted(pv.rex_id), json_quoted(dir),
	)
	conn_call_safe(app.conn, "session.new_split", payload, proc(user: rawptr, res, ec, em: string) {
		app := (^App)(user)
		if ec != "" { refused_post(app, em != "" ? em : ec); return }
		v, err := json.parse_string(res, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return }
		if bids, ok := json_field(v, "block_ids").(json.Array); ok && len(bids) > 0 {
			if bs, sok := bids[0].(json.String); sok { focus_post(app, "", bs) }
		}
	}, app)
}

pane_close :: proc(app: ^App) {
	s := shown_session(app)
	pv := focused_pane(app)
	if s == nil || pv == nil { return }
	conn_call(app.conn, "block.close", fmt.tprintf(`{{"session_id":%s,"block_id":%s}}`, json_quoted(s.rex_id), json_quoted(pv.rex_id)), refused_reply, app)
}

pane_clear :: proc(app: ^App) {
	s := shown_session(app)
	pv := focused_pane(app)
	if s == nil || pv == nil { return }
	conn_call(app.conn, "com.superlogical.terminal.clear", fmt.tprintf(`{{"session_id":%s,"block_id":%s}}`, json_quoted(s.rex_id), json_quoted(pv.rex_id)), refused_reply, app)
}

pane_focus :: proc(app: ^App, id: u32) {
	if app.focus == id { return }
	app.focus = id
	s := shown_session(app)
	pv := pane_view_of(app, id)
	if s == nil || pv == nil { return }
	conn_call(app.conn, "session.focus_block", fmt.tprintf(`{{"session_id":%s,"block_id":%s}}`, json_quoted(s.rex_id), json_quoted(pv.rex_id)), refused_reply, app)
}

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
HOST_PROMPT   :: "ardoise_host_add"
HOST_REMOVE   :: "ardoise_host_remove"

// "Add a computer": its name, then where its Rex server is, as `rex hosts add` takes them.
host_add_ask :: proc(app: ^App) {
	ui.line_edit_set(&app.host_field, "")
	ui.prompt_open(HOST_PROMPT, &app.host_field, {title = i18n.tr("Add a computer"),
		note = i18n.tr("Its name, then where its Rex server is: studio studio.tail1234.ts.net 192.168.1.20:7297"), act = i18n.tr("Add")})
}

host_remove_ask :: proc(app: ^App, h: ^Host) {
	if h == nil || h.id == "" { return }
	app.host_asked = h
	ui.confirm_open(HOST_REMOVE, {title = i18n.tr("Remove this computer?"), note = i18n.tr("Its sessions go on: only the list forgets it, on every device."), lines = {h.label}, act = i18n.tr("Remove"), act_intent = .Danger})
}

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

dialogs_follow :: proc(app: ^App) {
	if ui.prompt_answer(RENAME_PROMPT) == .Confirmed {
		name := strings.trim_space(ui.line_edit_string(&app.rename_field))
		s := shown_session(app)
		switch app.rename {
		case .Session:
			if s != nil {
				conn_call(app.conn, "session.set_label", fmt.tprintf(`{{"session_id":%s,"label":%s}}`, json_quoted(s.rex_id), json_quoted(name)), refused_reply, app)
			}
		case .Tab:
			if s != nil {
				if t := shown_tab(app); t != nil {
					conn_call(app.conn, "session.set_window_label", fmt.tprintf(`{{"session_id":%s,"window_id":%s,"label":%s}}`, json_quoted(s.rex_id), json_quoted(t.rex_id), json_quoted(name)), refused_reply, app)
				}
			}
		}
	}
	if ui.confirm_answer(LINK_CONFIRM) == .Confirmed && app.link_asked != "" { launch(app, .Url, app.link_asked) }
	if ui.prompt_answer(HOST_PROMPT) == .Confirmed {
		if !host_add(app, ui.line_edit_string(&app.host_field)) { say(app, i18n.tr("A computer needs a name and at least one address")) }
	}
	if ui.confirm_answer(HOST_REMOVE) == .Confirmed {
		// (still in the list: a host that went meanwhile is not removed twice)
		for h in hosts_shown(app.hosts) { if h == app.host_asked { host_remove(app, h) } }
		app.host_asked = nil
	}
}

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
		case '"':  strings.write_string(&b, `\"`)
		case '\\': strings.write_string(&b, `\\`)
		case:
			if c < 0x20 { fmt.sbprintf(&b, `\u%04x`, c) } else { strings.write_byte(&b, c) }
		}
	}
	strings.write_byte(&b, '"')
	return strings.to_string(b)
}

host_settle :: proc(app: ^App) { ui.wake_within(&app.main.state, 0) }

fmt_heap :: proc(format: string, args: ..any) -> string { return fmt.aprintf(format, ..args, allocator = runtime.heap_allocator()) }
