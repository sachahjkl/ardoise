package ardoise

// The window, built each frame: the title bar (the session's name, its tabs, each with what its programs say, the
// window's buttons), then the tab shown as its tree of panes, split by handles the pointer moves; the settings in its
// place when they are open. A frame computes nothing in proportion to a pane's output: each pane's view takes its
// screen's changed rows and draws its visible ones (termview).

import "core:fmt"
import "core:math"
import "core:sync"
import crash_bar "gt:crash_bar"
import "gt:draw"
import "gt:font"
import host "gt:host"
import i18n "gt:i18n"
import lucide "gt:lucide"
import "gt:platform"
import prefs_page "gt:prefs_page"
import "gt:ui"
import termview "termview"

TOOL_EM   :: 2.1
STATUS_EM :: 1.8
HALO_ROOM_PX :: 2
PANE_PAD  :: 4
// How long the window waits before it says that it is still reaching the server (a start finds it in milliseconds).
CONNECTING_SAY_MS :: 400.0

view_build :: proc(h: ^host.Host, size: host.Vec2) {
	app := (^App)(h.user)
	app.frame += 1
	em := ui.font_size()
	if prefs_page.themes_file_poll(&app.themes_file, &h.state) { host.host_settle(h) }
	// the shells' faces, at the first build (the toolkit's monospace is the build's): its bold and its italic
	if app.term_font == 0 {
		// (the family chosen in the settings' text faces, else Inconsolata compiled in: no file is read for a start)
		app.term_font = ui.text_face(.Mono)
		if app.term_font == 0 { app.term_font, _ = font.load_embedded(&app.shared.fonts, font.FALLBACK_MONO_DATA) }
		if app.term_font == 0 { app.term_font = ui.mono_font() }
		app.term_bold = font.styled_face(&app.shared.fonts, app.term_font, true, false)
		app.term_italic = font.styled_face(&app.shared.fonts, app.term_font, false, true)
		app.term_bold_italic = font.styled_face(&app.shared.fonts, app.term_font, true, true)
		// (Paper Mono's default features draw narrow spaces and duospace letters: a terminal is a grid, every glyph one
		// cell, so its faces take the grid's set)
		if font.family_of(&app.shared.fonts, app.term_font) == font.PAPER_MONO_FAMILY {
			grid := font.PAPER_MONO_GRID_FEATURES[:]
			for f in ([]^font.Font_Id{&app.term_font, &app.term_bold, &app.term_italic, &app.term_bold_italic}) {
				if f^ != 0 { f^ = font.with_features(&app.shared.fonts, f^, grid) }
			}
		}
	}
	model_take(app)
	colors_follow(app)
	focus_follow(app)
	full := platform.is_fullscreen(app.main.win)
	ui.next({width = ui.fill(), height = ui.fill(), axis = .Y})
	page := ui.build_box({.Draw_Background}, "###page")
	if ui.parent(page) {
		if !full {
			build_title(app, em)
			ui.hline(ui.fill())
			crash_bar.bar(&app.crash_bar, {name = APP_TITLE, version = APP_VERSION, repository = "sachahjkl/ardoise"})
		}
		ui.next({width = ui.fill(), height = ui.fill(), axis = .Y})
		frame := ui.build_box({}, "###frame")
		if ui.parent(frame) {
			if ui.views_frame(&app.views) {
				window_keys(app)
				if app.settings_open { settings_keys(app) }
				actions_build(app)
				dialogs_follow(app)
				ui.next({width = ui.fill(), height = ui.fill(), axis = .Y})
				if ui.column() {
					if app.settings_open { settings_build(app) } else { build_main(app, em) }
				}
				menus_build(app, em)
				about_modal_build(app)
				install_follow(app)
			}
		}
		if msg := status_words(app); msg != "" && !full {
			ui.hline(ui.fill())
			build_status(app, em, msg)
		}
	}
	taskbar_follow(app)
	title_follow(app)
}

////////////////////////////////
// The title bar: the session, its tabs

@(private = "file")
tool :: proc(app: ^App, a: Action, em: f32) {
	c := ACTIONS[a]
	ui.next({width = ui.px(em * TOOL_EM), height = ui.px(em * TOOL_EM), radius = em * 0.4})
	sig := ui.button(c.id, icon = c.icon, o = {tip = ui.command_tip(c), icon_font = ui.lucide_icons(), disabled = !action_enabled(app, a), lit = action_on(app, a)})
	ui.act_command(sig.box, c.id)
	if sig.clicked { action_run(app, a) }
}

@(private = "file")
build_title :: proc(app: ^App, em: f32) {
	ui.next({width = ui.fill(), height = ui.px(ui.dense(em * TOOL_EM) + 2 * (ui.MACHINED_OVERFLOW_PX + HALO_ROOM_PX) * ui.scale())})
	if ui.title_bar("###titlebar") {
		ui.space(ui.SPACE_2)
		s := shown_session(app)
		// the session: left click switches sessions, right click renames/creates/ends sessions
		// (with the sidebar, the session shown is its selected row: the title bar does not say it again)
		if !app.settings.sidebar || app.settings_open {
			name := s != nil ? fmt.tprintf("%s ▾", s.name) : APP_TITLE
			ui.next({width = ui.text_size(), height = ui.px(em * TOOL_EM), radius = em * 0.4})
			sig_sess := ui.button("###session", text = name, icon = lucide.LAYERS_2, o = {tip = ui.command_tip(ACTIONS[.Sessions]), icon_font = ui.lucide_icons()})
			if sig_sess.clicked { action_run(app, .Sessions) }
			if sig_sess.right_clicked { ui.menu_open(SESSION_MENU, ui.mouse_pos()) }
			ui.space(ui.CONTROL_GAP)
		}
		if s != nil && !app.settings_open {
			labels := make([]string, len(s.tabs), context.temp_allocator)
			icons := make([]string, len(s.tabs), context.temp_allocator)
			selected := 0
			for &t, i in s.tabs {
				labels[i] = fmt.tprintf("%s###tab%d", tab_label(&t), t.id)
				icons[i] = tab_icon(&t)
				if t.id == s.active { selected = i }
			}
			ui.next({height = ui.pct(1)})
			res := ui.tabs_ex("###tabs", labels, icons, &selected, {style = .Underline})
			if res.changed { tab_select(app, s.tabs[selected].id) }
			if res.closed >= 0 { tab_close_id(app, s.tabs[res.closed].rex_id) }
			if res.menu >= 0 {
				app.menu_tab = s.tabs[res.menu].id
				ui.menu_open(TAB_MENU, res.menu_at, from_keyboard = res.menu_keyboard)
			}
			tool(app, .New_Tab, em)
		}
		ui.next({width = ui.fill(), height = ui.pct(1)})
		ui.build_box({}, "###title_room")
		if app.settings_open {
			ui.next({width = ui.px(em * TOOL_EM), height = ui.px(em * TOOL_EM), radius = em * 0.4})
			if ui.button("back", icon = lucide.ARROW_LEFT, o = {tip = ui.key_tip(i18n.tr("Back to the shells"), {.Escape, {}}), icon_font = ui.lucide_icons()}).clicked { app.settings_open = false }
		} else {
			tool(app, .Split_Right, em)
			tool(app, .Split_Down, em)
			ui.space(ui.CONTROL_GAP)
			tool(app, .Settings, em)
		}
		if app.settings.system_title {
			ui.space(ui.SPACE_2)
		} else {
			ui.space(ui.TOOL_GAP)
			ui.window_buttons()
		}
	}
}

// What a tab's programs say, most urgent first: one waits for an answer (OSC 7501 blocked), failed, works (with a
// progress, OSC 9;4), has finished, rang its bell; else the program its active pane runs; else a shell.
tab_icon :: proc(t: ^Tab_M) -> string {
	rank := 0
	icon := lucide.TERMINAL
	if p := tab_pane(t, t.active); p != nil { icon = program_icon(p.program) }
	for &p in t.panes {
		r, i := 0, ""
		switch {
		case p.status == "blocked":                 r, i = 6, lucide.MESSAGE_CIRCLE_QUESTION_MARK
		case p.status == "error" || p.progress_error: r, i = 5, lucide.CIRCLE_X
		case p.status == "working" || p.progress != -1: r, i = 4, lucide.LOADER
		case p.status == "done":                    r, i = 3, lucide.CHECK_CIRCLE
		case p.bell:                                r, i = 2, lucide.BELL
		case p.last_exit > 0:                       r, i = 1, lucide.ALERT_CIRCLE
		}
		if r > rank { rank, icon = r, i }
	}
	return icon
}

// The icon of a program in the foreground (its name as program_name gives it); a shell at its prompt has none.
program_icon :: proc(program: string) -> string {
	switch program {
	case "":                                                               return lucide.TERMINAL
	case "claude", "opencode", "codex", "aider", "gemini", "goose", "amp":   return lucide.BOT
	case "nvim", "vim", "vi", "hx", "helix", "nano", "emacs", "kak", "micro": return lucide.PENCIL
	case "ssh", "mosh":                                                    return lucide.SERVER
	case "htop", "btop", "top", "atop":                                     return lucide.ACTIVITY
	}
	return lucide.PLAY
}

////////////////////////////////
// The body: the sidebar of hosts, then the tab's panes

@(private = "file")
build_main :: proc(app: ^App, em: f32) {
	if !app.settings.sidebar { build_body(app, em); return }
	ui.next({width = ui.fill(), height = ui.fill(), axis = .X})
	if ui.row() {
		sidebar_build(app, em)
		ui.next({width = ui.fill(), height = ui.fill(), axis = .Y})
		if ui.column() { build_body(app, em) }
	}
}

@(private = "file")
build_body :: proc(app: ^App, em: f32) {
	t := shown_tab(app)
	if t == nil || t.layout == nil {
		ui.next({width = ui.fill(), height = ui.fill(), bg = color_of(app.colors.background)})
		ui.build_box({.Draw_Background}, "###no_tab")
		return
	}
	node_build(app, t.layout, t, "")
}

@(private = "file")
node_build :: proc(app: ^App, n: ^Node_M, t: ^Tab_M, path: string) {
	if n.a == nil { pane_build(app, n.pane); return }
	across := n.axis == .Right
	// (the room the split had in the last frame; a split new in this frame has none yet: its parent's, which it fills)
	up := ui.parent_box().rect
	ui.next({width = ui.fill(), height = ui.fill(), axis = across ? .X : .Y})
	b := ui.build_box({}, fmt.tprintf("###split_%d_%s", t.id, path))
	// (the parent's scope is the if's: the children are built inside it)
	if ui.parent(b) {
		r := b.rect.max.x - b.rect.min.x > 1 ? b.rect : up
		room := across ? r.max.x - r.min.x : r.max.y - r.min.y
		key := split_key(t.id, path)
		ratio := n.ratio
		if r, held := app.ratios[key]; held { ratio = r }
		first := math.round(max(room, 1) * ratio)
		if across { ui.next({width = ui.px(first), height = ui.fill()}) } else { ui.next({width = ui.fill(), height = ui.px(first)}) }
		a := ui.build_box({.Clip}, fmt.tprintf("###split_a_%d_%s", t.id, path))
		if ui.parent(a) { node_build(app, n.a, t, fmt.tprintf("%sa", path)) }
		size := ratio
		res := ui.splitter(fmt.tprintf("###handle_%d_%s", t.id, path), across ? .X : .Y, &size, 0.1, 0.9, {unit = max(room, 1), default_size = 0.5, flush = true})
		if res.changed { app.ratios[key] = size }
		if res.finished {
			if s := shown_session(app); s != nil {
				before_p := tab_pane(t, node_first_pane(n.a))
				after_p := tab_pane(t, node_first_pane(n.b))
				if before_p != nil && after_p != nil {
					dir := across ? "horizontal" : "vertical"
					conn_call(app.conn, "session.resize_pane", fmt.tprintf(
						`{{"session_id":%s,"direction":%s,"before_block_id":%s,"after_block_id":%s,"ratio":%.4f}}`,
						json_quoted(s.rex_id), json_quoted(dir), json_quoted(before_p.rex_id), json_quoted(after_p.rex_id), size))
				}
			}
			n.ratio = size
			delete_key(&app.ratios, key)
		}
		ui.next({width = ui.fill(), height = ui.fill()})
		bb := ui.build_box({.Clip}, fmt.tprintf("###split_b_%d_%s", t.id, path))
		if ui.parent(bb) { node_build(app, n.b, t, fmt.tprintf("%sb", path)) }
	}
}

@(private = "file")
split_key :: proc(tab: u32, path: string) -> u32 {
	h := tab * 2654435761
	for ch in path { h = h * 31 + u32(ch) }
	return h
}

// A pane: its view, as large as its room. Without the keyboard, dimmed (the settings' choice).
@(private = "file")
pane_build :: proc(app: ^App, id: u32) {
	pv := pane_view_of(app, id)
	if pv == nil {
		ui.next({width = ui.fill(), height = ui.fill(), bg = color_of(app.colors.background)})
		ui.build_box({.Draw_Background}, fmt.tprintf("###pane_wait_%d", id))
		return
	}
	pv.view.fixed = {sync.atomic_load(&pv.size_cols), sync.atomic_load(&pv.size_rows)}
	style := term_style(app)
	if app.settings.dim && id != app.focus { style.dim = 0.32 }
	take := id == app.focus && app.focus_built != id
	_, _ = termview.build(&pv.view, style, take_focus = take, zoom_key = fmt.tprintf("pane%d", id))
	if id == app.focus { app.focus_built = id }
	if sync.atomic_load(&pv.loaded) && !app.glyphs_seen {
		app.glyphs_seen = true
		trace_mark(.First_Glyphs)
	}
}

term_style :: proc(app: ^App) -> termview.Style {
	bg := color_of(app.colors.background)
	accent := ui.theme_color("accent")
	return {
		fonts = &app.shared.fonts, font = app.term_font, font_bold = app.term_bold, font_italic = app.term_italic, font_bold_italic = app.term_bold_italic,
		font_size = app.settings.term_size * ui.scale(), pad = PANE_PAD * ui.scale(), background = bg,
		selection = draw.mix(bg, accent, 0.38), link = accent, faint = 0.55, cursor_alpha = 0.9, blink = app.settings.blink,
		line_height = app.settings.line_height,
	}
}

color_of :: proc(x: u32) -> draw.Color { return draw.hex(x << 8 | 0xff) }

////////////////////////////////
// What follows the frame

// The theme shown, in every pane and on the server: the colours of a pane follow the window's.
@(private = "file")
colors_follow :: proc(app: ^App) {
	if app.theme_shown.key == app.colors_key && app.colors_key != 0 { return }
	app.colors_key = app.theme_shown.key
	app.colors = term_colors(&app.theme_shown)
	c := app.conn
	if c == nil { return }
	sync.lock(&c.lock)
	for _, pv in c.panes {
		termview.screen_colors(&pv.screen, app.colors.background, app.colors.foreground, app.colors.cursor, &app.colors.palette)
		termview.recolour(&pv.view)
	}
	sync.unlock(&c.lock)
	sync.lock(&c.lock)
	for _, pv in c.panes {
		payload := fmt.tprintf(`{{"session_id":%s,"block_id":%s,"args":%s}}`,
			json_quoted(pv.session_rex_id), json_quoted(pv.rex_id), term_colors_rex_json(&app.colors))
		conn_call(c, "com.superlogical.terminal.set_theme", payload)
	}
	sync.unlock(&c.lock)
}

// A pane the server made for a key (a new tab, a split) takes the keyboard when the model brings it.
@(private = "file")
focus_follow :: proc(app: ^App) {
	if app.focus_asked == 0 { return }
	m := app.model
	if m == nil { return }
	for &s in m.sessions {
		for &t in s.tabs {
			if tab_pane(&t, app.focus_asked) == nil { continue }
			app.session = s.id
			s.active = t.id
			app.focus = app.focus_asked
			app.focus_built = 0
			app.focus_asked = 0
			return
		}
	}
}

// The taskbar's button: the progress of the session's programs (OSC 9;4 and 7501), the panes that wait for an answer as
// its badge, and its attention while one waits and the window is not in front.
@(private = "file")
taskbar_follow :: proc(app: ^App) {
	s := shown_session(app)
	if s == nil { return }
	sum, count, waiting, failed := 0, 0, 0, false
	indeterminate := false
	for &t in s.tabs {
		for &p in t.panes {
			if p.status == "blocked" { waiting += 1 }
			if p.progress_error { failed = true }
			if p.progress >= 0 { sum += p.progress; count += 1 } else if p.progress == -2 { indeterminate = true }
		}
	}
	w := app.main.win
	switch {
	case failed:        platform.taskbar_progress(w, .Error, count > 0 ? f32(sum) / f32(count * 100) : 1)
	case count > 0:     platform.taskbar_progress(w, .Normal, f32(sum) / f32(count * 100))
	case indeterminate: platform.taskbar_progress(w, .Indeterminate)
	case:               platform.taskbar_progress(w, .None)
	}
	platform.taskbar_badge(w, waiting)
	platform.taskbar_attention(w, waiting > 0 && !w.active)
}

@(private = "file")
title_follow :: proc(app: ^App) {
	title := APP_TITLE
	if t := shown_tab(app); t != nil {
		s := shown_session(app)
		title = fmt.tprintf("%s — %s", tab_label(t), s.name)
	}
	if title != app.title_said {
		delete(app.title_said)
		app.title_said = fmt_heap("%s", title)
		platform.set_title(app.main.win, title)
	}
}

////////////////////////////////
// The status: only when something is to be said

@(private = "file")
status_words :: proc(app: ^App) -> string {
	if app.status != "" && ui.now_ms() < app.status_until { return app.status }
	c := app.conn
	if c == nil { return "" }
	switch sync.atomic_load(&c.state) {
	case .Ready:      return ""
	case .Connecting:
		if ui.now_ms() < CONNECTING_SAY_MS { ui.wake_within(&app.main.state, int(CONNECTING_SAY_MS)); return "" }
		return i18n.tr("Reaching the server of the sessions…")
	case .Lost:       return i18n.tr("The server does not answer: trying again (the shells go on)")
	case .Refused:
		sync.lock(&c.lock)
		defer sync.unlock(&c.lock)
		return fmt.tprintf("%s", c.why)
	}
	return ""
}

@(private = "file")
build_status :: proc(app: ^App, em: f32, msg: string) {
	ui.next({width = ui.fill(), height = ui.px(ui.dense(em * STATUS_EM))})
	ui.a11y({role = .Status, live = .Polite})
	if ui.row(.Center) {
		ui.space(ui.SPACE_3)
		ui.next({height = ui.px(ui.dense(em * (STATUS_EM - 0.45)))})
		if b := prefs_page.update_badge(app.updates.updater, proc(user: rawptr) { app_restart((^App)(user)) }, app); b != nil {
			ui.space(ui.CONTROL_GAP)
		}
		if ui.style({font_size = em * 0.88}) {
			if ui.tags("weak") {
				ui.next({width = ui.fill(), flags = {.Selectable}})
				ui.label(fmt.tprintf("%s###status", msg))
			}
		}
		ui.space(ui.SPACE_3)
	}
}

////////////////////////////////
// The pane's menu

MENU_WIDTH_EM :: 15
SESSION_MENU  :: "###session_menu"
TAB_MENU      :: "###tab_menu"

menus_build :: proc(app: ^App, em: f32) {
	host_menu_build(app, em)
	tab_menu_build(app, em)
	if ui.menu(SESSION_MENU, em * MENU_WIDTH_EM) {
		item(app, .Sessions)
		item(app, .New_Session)
		item(app, .Rename_Session)
		ui.menu_separator()
		item(app, .Kill_Session)
	}
	if ui.menu(PANE_MENU, em * MENU_WIDTH_EM) {
		item(app, .Copy)
		item(app, .Paste)
		item(app, .Select_All)
		ui.menu_separator()
		item(app, .Split_Right)
		item(app, .Split_Down)
		ui.menu_separator()
		item(app, .Rename_Tab)
		item(app, .Clear)
		ui.menu_separator()
		item(app, .Close_Pane)
	}
}

// A tab's menu (a right click on it): it is shown first, so the actions on "the tab" act on it.
@(private = "file")
tab_menu_build :: proc(app: ^App, em: f32) {
	// (the menu's scope is its if's: its items are built inside it)
	if ui.menu(TAB_MENU, em * MENU_WIDTH_EM) {
		s := shown_session(app)
		t := session_tab(s, app.menu_tab)
		if t == nil { return }
		if ui.menu_item(i18n.tr("New tab"), ui.command_shortcut(ACTIONS[.New_Tab]), icon = ACTIONS[.New_Tab].icon).clicked { tab_new(app) }
		if ui.menu_item(i18n.tr("Rename the tab…"), "", icon = lucide.PENCIL).clicked { tab_select(app, t.id); rename_ask(app, .Tab) }
		ui.menu_separator()
		if ui.menu_item(i18n.tr("Close the tab"), ui.command_shortcut(ACTIONS[.Close_Tab]), icon = ACTIONS[.Close_Tab].icon).clicked { tab_close_id(app, t.rex_id) }
		if ui.menu_item(i18n.tr("Close the other tabs"), "", disabled = len(s.tabs) < 2, icon = lucide.X).clicked {
			for &o in s.tabs { if o.id != t.id { tab_close_id(app, o.rex_id) } }
			tab_select(app, t.id)
		}
	}
}

@(private = "file")
item :: proc(app: ^App, a: Action) {
	c := ACTIONS[a]
	sig := ui.menu_item(i18n.tr(c.label), ui.command_shortcut(c), checked = c.toggle && action_on(app, a), disabled = !action_enabled(app, a), icon = c.icon)
	ui.act_command(sig.box, c.id)
	if sig.clicked { action_run(app, a) }
}
