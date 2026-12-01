package ardoise

// The window's input before the interface sees it: the keys go to the pane with the keyboard, the pointer to the pane
// that holds a press, else to the one under it (termview.event). What the window does itself stays the interface's: its
// keys (actions.odin), a dialog's or the palette's input, the settings, the title bar. A pane's outcome that needs the
// window (copy, paste, a menu, a link) is done here.

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "core:sync"
import host "gt:host"
import i18n "gt:i18n"
import "gt:platform"
import "gt:ui"
import termview "termview"

app_input :: proc(h: ^host.Host, events: []platform.Event) -> []platform.Event {
	app := (^App)(h.user)
	kept := make([dynamic]platform.Event, 0, len(events), context.temp_allocator)
	st := &h.state
	covered := app.settings_open || ui.palette_is_open(&app.palette) || len(st.modals_open) > 0 || len(st.menus) > 0
	keyboard := covered ? nil : focused_pane(app)
	for e in events {
		out := termview.Outcome.Ignored
		pv: ^Pane_View
		#partial switch e.kind {
		case .Clipboard_Data:
			if e.clipboard.id == app.clip_id && e.clipboard.ok {
				if p := pane_view_of(app, app.clip_pane); p != nil { termview.paste(&p.view, e.clipboard.text) }
				continue
			}
		case .Key_Press:
			if action_key(e.key, e.mods) { break }   // (the window's: read by window_keys in the build)
			// (the toolkit's debug window: its key is read at the end of the build, so a shell must not take it first)
			if ui.DEBUG_WINDOW && e.key == .D && e.mods == {.Ctrl, .Alt, .Shift} { break }
			pv = keyboard
			if pv != nil { out = termview.event(&pv.view, e) }
		case .Key_Release, .Text:
			pv = keyboard
			if pv != nil { out = termview.event(&pv.view, e) }
		case .Scroll, .Mouse_Press:
			if covered { break }
			pv = pane_at(app, e.pos)
			if pv == nil { break }
			if e.kind == .Mouse_Press && pv.id != app.focus { pane_focus(app, pv.id) }
			out = termview.event(&pv.view, e)
		case .Mouse_Release, .Mouse_Move:
			pv = pane_pressed(app)
			if pv == nil && !covered { pv = pane_at(app, e.pos) }
			if pv == nil { break }
			was := pv.view.press
			out = termview.event(&pv.view, e)
			// (a selection made with the pointer: to the clipboard at once, when the settings say so)
			if was == .Select && pv.view.press == .None && app.settings.copy_select {
				if text := termview.selection_text(&pv.view, context.temp_allocator); text != "" { platform.set_clipboard(app.main.win, text) }
			}
		}
		outcome(app, pv, out, e.pos)
		if out == .Ignored { append(&kept, e) }
	}
	return kept[:]
}

@(private = "file")
outcome :: proc(app: ^App, pv: ^Pane_View, out: termview.Outcome, at: [2]f32) {
	if pv == nil { return }
	switch out {
	case .Ignored, .Taken:
	case .Copy:  copy_selection(app)
	case .Paste: paste_ask(app)
	case .Menu:  app.menu_pane, app.menu_at = pv.id, at; ui.menu_open(PANE_MENU, at)
	case .Open_Link:
		uri := pv.view.link_uri
		// (a page of the web opens at once; anything else, a file, a scheme of a program, asks first)
		if strings.has_prefix(uri, "http://") || strings.has_prefix(uri, "https://") {
			launch(app, .Url, uri)
		} else {
			link_ask(app, uri)
		}
	}
	host_settle(app)
}

// The pane under `p` in the window, by the last frame's layout (nil: none).
pane_at :: proc(app: ^App, p: [2]f32) -> ^Pane_View {
	c := app.conn
	if c == nil { return nil }
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	t := shown_tab(app)
	if t == nil { return nil }
	ids := make([dynamic]u32, context.temp_allocator)
	node_panes_m(t.layout, &ids)
	for id in ids {
		pv := c.panes[id]
		if pv != nil && termview.contains(&pv.view, p) { return pv }
	}
	return nil
}

// The pane that holds a press (its release comes wherever the pointer is).
pane_pressed :: proc(app: ^App) -> ^Pane_View {
	c := app.conn
	if c == nil { return nil }
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	for _, pv in c.panes { if pv.view.press != .None { return pv } }
	return nil
}

////////////////////////////////
// What the server says besides the model

event_take :: proc(app: ^App, text: string, c: ^Conn) {
	v, err := json.parse_string(text, parse_integers = true, allocator = context.temp_allocator)
	if err != nil { return }
	pane := u32(json_int(v, "pane"))
	switch json_text(v, "event") {
	case "perform":
		perform(app, c, json_text(v, "call_id"), json_text(v, "action"), json_text(v, "url"))
	case "bell":
		// (the window not in front: the taskbar asks for attention)
		if !app.main.win.active { platform.taskbar_attention(app.main.win, true) }
	case "notify":
		title, body := json_text(v, "title"), json_text(v, "body")
		shown := app.main.win.active && pane_shown(app, pane)
		if !shown {
			if title == "" { title = APP_TITLE }
			launch(app, .Notify, title, body)
		}
	case "clipboard":
		if app.settings.clipboard {
			platform.set_clipboard(app.main.win, json_text(v, "text"))
			say(app, i18n.tr("A program copied to the clipboard"))
		}
	case "exit":
		code := json_int(v, "code")
		if code != 0 { say(app, i18n.tr("A program ended with code %d"), code) }
	}
}

// What this window does for another client (client.perform): `rex open` asks client.url.open. A web page opens at
// once; any other link asks first, as a link of a shell does, since any client of the server may ask. The reply goes
// back on the connection that asked.
perform :: proc(app: ^App, c: ^Conn, call_id, action, url: string) {
	reply: string
	switch {
	case action != CLIENT_URL_OPEN:
		reply = fmt.tprintf(`{{"call_id":%s,"error":{{"code":"not_supported","message":%s}}}}`, json_quoted(call_id), json_quoted(fmt.tprintf("Ardoise has no action %s", action)))
	case url == "":
		reply = fmt.tprintf(`{{"call_id":%s,"error":{{"code":"bad_request","message":"no url"}}}}`, json_quoted(call_id))
	case:
		if strings.has_prefix(url, "http://") || strings.has_prefix(url, "https://") { launch(app, .Url, url) } else { link_ask(app, url) }
		reply = fmt.tprintf(`{{"call_id":%s,"result":null}}`, json_quoted(call_id))
	}
	conn_call(c, "client.reply", reply)
}

// Whether a pane is in the tab shown.
pane_shown :: proc(app: ^App, pane: u32) -> bool {
	t := shown_tab(app)
	if t == nil { return false }
	return tab_pane(t, pane) != nil
}

PANE_MENU :: "###pane_menu"

_ :: fmt
