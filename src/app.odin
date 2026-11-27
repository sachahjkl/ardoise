package ardoise

// The window's state. Everything here belongs to the interface's thread; the connection's threads hand over what they
// receive under its lock (connection.odin), and a post wakes the window. Reading the preferences, the themes file and
// the last crash at the start is the one exception to "no file on this thread": they size and style the window before
// it is shown. Whatever else waits on the system is a task.

import "base:runtime"
import "core:log"
import "core:strings"
import "core:sync"
import config "gt:config"
import crash_bar "gt:crash_bar"
import "gt:devtools"
import "gt:font"
import host "gt:host"
import i18n "gt:i18n"
import "gt:platform"
import prefs_page "gt:prefs_page"
import process "gt:process"
import "gt:render"
import setup "gt:setup"
import tasks "gt:tasks"
import "gt:ui"
import termview "termview"

PROGRAM_CATALOGUES :: []i18n.Catalog{{"fr", #load("../i18n/fr.txt", string)}}
CHANGELOG :: #load("../CHANGELOG.md", string)

App :: struct {
	shared:        host.Shared,
	main:          host.Host,
	headless:      bool,
	frame:         u64,
	quit:          bool,
	launch_after:  string,
	exe:           string,
	pool:          tasks.Pool,
	install:       prefs_page.Install,
	opened:        [dynamic]string,   // headless: what a launch would have started (owned)

	prefs:         config.Prefs,
	prefs_writer:  config.User_Writer,
	prefs_path:    string,
	settings:      Settings,
	standard:      prefs_page.Standard_Watch,
	themes_file:   prefs_page.Themes_File,
	theme_shown:   ui.Theme_Shown,
	placement:     prefs_page.Placement_Keeper,
	licence:       prefs_page.Licence,
	updates:       prefs_page.Updates,
	changelog:     prefs_page.Changelog,
	settings_open: bool,
	settings_page: prefs_page.Page,

	keymap:        ui.Keymap,
	views:         ui.Views,
	palette:       ui.Command_Palette,
	palette_state: Palette_State,
	sheet:         ui.Shortcuts_Sheet,
	announcer:     ui.Announcer,
	crash_bar:     crash_bar.Bar,
	devtools:      ^devtools.Server,
	status:        string,
	status_until:  f64,

	// the terminal
	conn:          ^Conn,
	model:         ^Model,         // the model the frame reads (the connection's, swapped under its lock: model_take)
	model_serial:  u64,
	session:       u32,            // the session shown
	focus:         u32,            // the pane with the keyboard
	focus_asked:   u32,
	focus_built:   u32,            // the pane the last build gave the keyboard to (another: given again)
	title_said:    string,         // the window's title as last set (owned)            // a pane the server is making (a new tab, a split): it takes the keyboard when it comes
	colors:        Term_Colors,
	colors_key:    u64,            // the theme they were made for
	term_font, term_bold, term_italic, term_bold_italic: font.Font_Id,
	zooms:         ui.Zoom_Memory, // each pane's zoom, by its id
	ratios:        map[u32]f32,    // a split's share while its handle is dragged, by its first pane
	clip_id:       u64,            // the clipboard read asked (a paste), and for which pane
	clip_pane:     u32,
	glyphs_seen:   bool,           // (the start's trace: a frame drew a pane's text)
	menu_pane:     u32,            // the pane a right click opened the menu of, and where
	menu_at:       [2]f32,
	link_asked:    string,         // a link that is not a web page, asked before it opens (owned)
	rename:        Rename_What,    // the rename prompt: of the session or of the tab
	rename_field:  ui.Line_Edit,
}

App_Options :: struct {
	conn:       ^Conn,
	headless:   bool,
	size:       [2]int,
	pref_args:  []string,
	last_crash: string,
}

app_open :: proc(o: App_Options) -> ^App {
	context.allocator = runtime.heap_allocator()
	app := new(App)
	app.headless = o.headless
	app.conn = o.conn
	app.exe = strings.clone(process.executable_path())
	crash_bar.init(&app.crash_bar, o.last_crash)
	_, problems := prefs_open(&app.prefs, o.pref_args, read_file = !o.headless)
	for p in problems { log.warnf("ardoise: %s", p) }
	app.settings = prefs_read(&app.prefs)
	if !o.headless {
		prefs_page.language_start(&app.prefs, PROGRAM_CATALOGUES)
		app.prefs_path = prefs_file(context.allocator)
		config.user_writer_start(&app.prefs_writer, &app.prefs, app.prefs_path)
	}
	prefs_page.themes_file_init(&app.themes_file, o.headless ? "" : themes_file(), themes())
	prefs_page.install_init(&app.install, &app.prefs, setup_options(), &app.announcer)
	if !o.headless { platform.set_app_id(APP_NAME) }
	size := o.size != {} ? o.size : app.settings.size
	if !host.host_open(&app.main, &app.shared, {title = APP_TITLE, size = size, integrated_title = !o.headless && !app.settings.system_title, headless = o.headless}, view_build, app) {
		app_free(app)
		return nil
	}
	h := &app.main
	if o.headless { platform.set_integrated_title(h.win, !app.settings.system_title) }
	if r := config.ref_of(&app.prefs, prefs_page.SYSTEM_TITLE_PREF); r != config.NO_REF {
		config.entry(&app.prefs, r).def.hidden = !platform.system_title_available(h.win)
	}
	prefs_page.install_vendor_mark(&app.install, &app.shared.r, VENDOR_MARK_PNG)
	tasks.start(&app.pool, {threads = 1, grow = 2})
	if !o.headless { ui.views_init(&app.views, {path = views_path()}) } else { ui.views_init(&app.views, {}) }
	ui.set_views(&h.state, &app.views)
	ui.views_set_windows(&app.views, host.view_windows(h.shared))
	ui.keymap_known(&app.keymap, actions_known())
	ui.keymap_use(&h.state, &app.keymap)
	app.announcer = {mode = announce_mode(app), window = h.win, state = &h.state}
	prefs_page.standard_watch(&app.standard, &app.prefs, &h.state, {renderer = &app.shared.r, fonts = &app.shared.fonts, partial_redraw = &h.partial_redraw, pacer = &h.pacer, keymap = &app.keymap})
	h.state.icon_font = ui.lucide_icons()
	h.params = app_params
	h.input = app_input
	h.close_asked = proc(h: ^host.Host) { (^App)(h.user).quit = true }
	licence_init(app)
	if !o.headless {
		app.devtools = devtools.start_from_env(h.win, APP_NAME)
		h.before_input = proc(h: ^host.Host) { app := (^App)(h.user); devtools.service(app.devtools, &h.state, &app.shared.r) }
		prefs_page.placement_restore(&app.placement, &app.prefs, h.win)
		updates_init(app)
		app.changelog.english = CHANGELOG
		prefs_page.changelog_after_update(&app.changelog, &app.prefs, APP_VERSION, &app.announcer, proc(user: rawptr) {
			app := (^App)(user)
			app.settings_open = true
			prefs_page.show(&app.settings_page, &app.prefs, settings_options(app), prefs_page.CHANGELOG_PAGE)
		}, app)
	}
	palette_init(app)
	debug_panel_register(app)
	app.ratios = make(map[u32]f32)
	// the connection wakes this window from its threads
	if c := app.conn; c != nil {
		sync.lock(&c.lock)
		c.wake_user = app
		c.wake = proc(user: rawptr) {
			app := (^App)(user)
			ui.post(&app.main.state, proc(data: rawptr, _: u64) {
				app := (^App)(data)
				sync.atomic_store(&app.conn.wake_owed, false)
				host.host_settle(&app.main)
			}, app)
		}
		sync.unlock(&c.lock)
		conn_wake(c)
	}
	return app
}

// One turn of the program's loop after the wait.
app_step :: proc(app: ^App) {
	app_updates_follow(app)
	if !app.headless {
		prefs_page.placement_track(&app.placement, &app.prefs, app.main.win, ui.now_ms())
		config.user_writer_save(&app.prefs_writer, &app.prefs)
		if config.user_writer_failed(&app.prefs_writer) { say(app, i18n.tr("The preferences cannot be written")) }
	}
	if !app.quit && !platform.is_closed(app.main.win) { host.host_frame(&app.main) }
	trace_report()
}

app_close :: proc(app: ^App) {
	context.allocator = runtime.heap_allocator()
	if !app.headless && app.main.win != nil { prefs_page.placement_keep(&app.placement, &app.prefs, app.main.win) }
	ui.post_close(&app.main.state)
	// (the window closed: its panes are let go; the server keeps them)
	conn_stop(app.conn)
	app.conn = nil
	tasks.stop(&app.pool)
	prefs_page.updates_stop(&app.updates)
	devtools.stop(app.devtools)
	ui.chores_stop()
	prefs_page.install_end(&app.install)
	prefs_page.changelog_destroy(&app.changelog)
	crash_bar.destroy(&app.crash_bar)
	ui.views_destroy(&app.views)
	host.host_close(&app.main)
	prefs_page.install_launch(&app.install)
	launch := app.launch_after
	app.launch_after = ""
	app_free(app)
	if launch != "" {
		if !setup.launch(launch, nil) { log.errorf("ardoise: %s does not start", launch) }
		delete(launch)
	}
}

@(private = "file")
app_free :: proc(app: ^App) {
	delete(app.status)
	delete(app.exe)
	delete(app.link_asked)
	delete(app.title_said)
	ui.line_edit_destroy(&app.rename_field)
	for o in app.opened { delete(o) }
	delete(app.opened)
	delete(app.ratios)
	ui.zoom_memory_destroy(&app.zooms)
	model_free(app.model)
	ui.palette_destroy(&app.palette)
	ui.shortcuts_sheet_destroy(&app.sheet)
	prefs_page.destroy(&app.settings_page)
	prefs_page.themes_file_destroy(&app.themes_file)
	licence_destroy(app)
	settings_free(&app.settings)
	prefs_page.standard_unwatch(&app.standard)
	ui.keymap_destroy(&app.keymap)
	if !app.headless { config.user_writer_stop(&app.prefs_writer, &app.prefs) }
	prefs_page.placement_keeper_destroy(&app.placement)
	config.prefs_destroy(&app.prefs)
	delete(app.prefs_path)
	free(app)
}

@(private = "file")
app_params :: proc(h: ^host.Host, bp: ^ui.Build_Params) {
	app := (^App)(h.user)
	choice := prefs_page.appearance_choice(app.settings.look)
	if ui.theme_show(&app.shared.theme, app.themes_file.all[:], choice, &app.theme_shown, render.blend_space(&app.shared.r)) {
		platform.set_dark_title(h.win, !app.theme_shown.light)
		h.background = ui.theme_lookup(&app.shared.theme, {}, "background")
	}
	bp.base = ui.Style{pref = {.X = ui.text_size(), .Y = ui.px(28)}, font = app.shared.font, font_size = app.settings.look.font_size, text_pad = 6, cursor = .Arrow}
}

announce_mode :: proc(app: ^App) -> ui.Announce_Mode { return app.headless ? .Window : app.settings.messages }

app_title_follow :: proc(app: ^App) { platform.set_integrated_title(app.main.win, !app.settings.system_title) }

say :: proc(app: ^App, format: string, args: ..any) {
	delete(app.status, runtime.heap_allocator())
	app.status = fmt_heap(format, ..args)
	app.status_until = ui.now_ms() + STATUS_SHOWN_MS
	ui.wake_within(&app.main.state, STATUS_SHOWN_MS + 1)
}

STATUS_SHOWN_MS :: 3000


////////////////////////////////
// The model and the panes, each frame

// The connection's newest model taken, and what follows it: the session shown kept (or the first), its panes attached,
// the panes of other sessions let go, the events read.
model_take :: proc(app: ^App) {
	c := app.conn
	if c == nil { return }
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	if c.model != nil && c.model.serial != app.model_serial {
		model_free(app.model)
		app.model, app.model_serial = c.model, c.model.serial
		c.model = nil
		// (the frame's model stays the App's; the connection's next one replaces it)
	}
	m := app.model
	if m != nil {
		if model_session(m, app.session) == nil { app.session = len(m.sessions) > 0 ? m.sessions[0].id : 0 }
		c.shown = app.session
		panes_follow(app, m)
	}
	events := c.events
	c.events = make([dynamic]string, runtime.heap_allocator())
	sync.unlock(&c.lock)
	for e in events { event_take(app, e); delete(e, runtime.heap_allocator()) }
	delete(events)
	sync.lock(&c.lock)
	// the panes detached whose reader let go
	for i := len(c.graveyard) - 1; i >= 0; i -= 1 {
		pv := c.graveyard[i]
		if sync.atomic_load(&pv.holds) == 0 { unordered_remove(&c.graveyard, i); pane_view_free(pv) }
	}
}

// (under the connection's lock) The panes of the session shown are attached, each tab's; the others are let go.
@(private = "file")
panes_follow :: proc(app: ^App, m: ^Model) {
	c := app.conn
	want := make(map[u32]bool, allocator = context.temp_allocator)
	if s := model_session(m, app.session); s != nil {
		for &t in s.tabs {
			ids := make([dynamic]u32, context.temp_allocator)
			node_panes_m(t.layout, &ids)
			for id in ids {
				want[id] = true
				if c.panes[id] == nil {
					p := tab_pane(&t, id)
					size := c.estimate
					if p != nil && p.cols > 0 { size.cols, size.rows = u16(p.cols), u16(p.rows) }
					pv := pane_view_attach(c, id, size)
					termview.screen_colors(&pv.screen, app.colors.background, app.colors.foreground, app.colors.cursor, &app.colors.palette)
				}
			}
		}
		if t := session_tab(s, s.active); t != nil {
			if app.focus == 0 || tab_pane(t, app.focus) == nil { app.focus = t.active }
		}
	}
	gone := make([dynamic]^Pane_View, context.temp_allocator)
	for id, pv in c.panes { if !want[id] { append(&gone, pv) } }
	for pv in gone { pane_view_detach(c, pv) }
}
