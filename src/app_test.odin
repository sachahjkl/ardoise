package ardoise

// End-to-end headless tests of Ardoise as a native Rex client, plus UI regression tests (Ctrl+K generalized palette,
// ui.about_modal, scroll preservation on split) that run everywhere even when `rex` is not installed on a CI runner.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:time"
import base "gt:base"
import debug "gt:debug"
import "gt:font"
import host "gt:host"
import process "gt:process"
import "gt:testkit"
import session "gt:testkit/session"
import "gt:ui"
import rex "rex"
import termview "termview"

Test_Rex :: struct {
	sock: string,
	child: os.Process,
	has:  bool,
}

// Starts an isolated `rex server run --listen unix://<tmp>/rex.sock` for one test, with its own state and no
// configuration file of the person's. Returns has=false only when `rex` is not installed (a CI runner): a `rex` that is
// there and does not start fails the test, so the live tests never skip in silence.
// `tcp_port`: it also listens on 127.0.0.1 there, for anyone (a host on the network); `name`: its folder's.
test_rex_start :: proc(t: ^testing.T, tcp_port := 0, name := "ardoise-rex", loc := #caller_location) -> ^Test_Rex {
	context.allocator = runtime.heap_allocator()
	tr := new(Test_Rex)
	when ODIN_OS != .Linux { return tr }
	dir := testkit.temp_folder(t, name)
	tr.sock = fmt.aprintf("%s/rex.sock", dir)
	ep := fmt.tprintf("unix://%s", tr.sock)
	config := fmt.tprintf("%s/init.lua", dir)
	// (the shells start with the test's own home and a plain sh: nothing of the person's profile, its prompt or its
	// keyboard protocol changes what a test types and reads)
	env := make([dynamic]string, context.temp_allocator)
	all, _ := os.environ(context.temp_allocator)
	for kv in all {
		if strings.has_prefix(kv, "HOME=") || strings.has_prefix(kv, "XDG_CONFIG_HOME=") || strings.has_prefix(kv, "SHELL=") || strings.has_prefix(kv, "REX_") { continue }
		append(&env, kv)
	}
	append(&env, fmt.tprintf("HOME=%s", dir), fmt.tprintf("XDG_CONFIG_HOME=%s/config", dir), "SHELL=/bin/sh")
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "rex", "server", "run", "--listen", ep, "--state-dir", dir, "--config", config, "--restore=false")
	if tcp_port != 0 { append(&command, "--extra-listen", fmt.tprintf("http://127.0.0.1:%d", tcp_port), "--allow-anonymous") }
	p, err := process.start({command = command[:], env = env[:]})
	if err != nil { return tr }
	tr.child = p
	tr.has = true
	began := time.tick_now()
	for time.tick_since(began) < 8 * time.Second {
		if os.exists(tr.sock) {
			if c, why := rex.control_connect(tr.sock, "probe", "0.2.0", {}, autostart = false); why == "" {
				rex.control_destroy(c)
				return tr
			}
		}
		time.sleep(15 * time.Millisecond)
	}
	_ = os.process_kill(tr.child)
	_, _ = os.process_wait(tr.child)
	tr.has = false
	testing.fail_now(t, "rex is installed but its test server did not answer", loc)
}

test_rex_stop :: proc(tr: ^Test_Rex) {
	if tr == nil { return }
	if tr.has {
		if c, why := rex.control_connect(tr.sock, "stop", "0.2.0", {}, autostart = false); why == "" {
			_, _, _ = rex.control_call_wait(c, "server.stop", "{}", timeout = 2 * time.Second, allocator = context.temp_allocator)
			rex.control_destroy(c)
		}
		_ = os.process_kill(tr.child)
		_, _ = os.process_wait(tr.child)
	}
	delete(tr.sock, runtime.heap_allocator())
	free(tr, runtime.heap_allocator())
}

test_prefs :: proc(prefs: []string) -> []string {
	out := make([dynamic]string, 0, len(prefs) + 2, context.temp_allocator)
	append(&out, "--pref", "appearance.mode=dark")
	append(&out, ..prefs)
	return out[:]
}

// Opens a headless Ardoise window against an isolated Rex server (when available). If `rex` is unavailable, returns
// ok=false so live-shell tests skip cleanly.
start_live :: proc(t: ^testing.T, size := [2]int{1000, 640}, prefs: []string = nil, loc := #caller_location) -> (s: ^session.Session, app: ^App, ok: bool) {
	context.allocator = runtime.heap_allocator()
	tr := test_rex_start(t)
	if !tr.has {
		test_rex_stop(tr)
		return nil, nil, false
	}
	conn := conn_start({tr.sock})
	app = app_open({conn = conn, headless = true, size = size, pref_args = test_prefs(prefs)})
	if !testing.expect(t, app != nil, "ardoise opens", loc = loc) {
		conn_stop(conn)
		test_rex_stop(tr)
		return nil, nil, false
	}
	Closing :: struct { app: ^App, tr: ^Test_Rex }
	cl := new(Closing)
	cl^ = {app, tr}
	testing.cleanup(t, proc(p: rawptr) {
		cl := (^Closing)(p)
		app_close(cl.app)
		test_rex_stop(cl.tr)
		free(cl, runtime.heap_allocator())
	}, cl)
	s = session.attach(t, {win = app.main.win, state = &app.main.state, renderer = &app.shared.r, user = app, allocator = context.allocator,
		frame = proc(user: rawptr) { host.host_frame(&(^App)(user).main) }}, loc)
	return s, app, true
}

// Opens a headless Ardoise window with no server connection (for pure UI tests: palette, About modal, themes).
start_ui :: proc(t: ^testing.T, size := [2]int{1000, 640}, prefs: []string = nil, loc := #caller_location) -> (s: ^session.Session, app: ^App) {
	context.allocator = runtime.heap_allocator()
	app = app_open({conn = nil, headless = true, size = size, pref_args = test_prefs(prefs)})
	if !testing.expect(t, app != nil, "ardoise opens", loc = loc) { session.stop_test(t, "no application", loc) }
	testing.cleanup(t, proc(p: rawptr) { app_close((^App)(p)) }, app)
	s = session.attach(t, {win = app.main.win, state = &app.main.state, renderer = &app.shared.r, user = app, allocator = context.allocator,
		frame = proc(user: rawptr) { host.host_frame(&(^App)(user).main) }}, loc)
	return
}

// Legacy helper used by shots_test / theme_test.
start :: proc(t: ^testing.T, size := [2]int{1000, 640}, prefs: []string = nil, loc := #caller_location) -> (s: ^session.Session, app: ^App) {
	if ls, la, ok := start_live(t, size, prefs, loc); ok { return ls, la }
	return start_ui(t, size, prefs, loc)
}

pane_says :: proc(s: ^session.Session, app: ^App, what: string) -> bool {
	pv := focused_pane(app)
	if pv == nil || !sync.atomic_load(&pv.loaded) { return false }
	return strings.contains(termview.screen_text(&pv.screen, context.temp_allocator), what)
}

shell_ready :: proc(s: ^session.Session, app: ^App) -> bool {
	pv := focused_pane(app)
	return pv != nil && sync.atomic_load(&pv.loaded)
}

// Ctrl+K opens the generalized palette (empty query, showing all commands & sessions), NOT locked to "@" sessions.
@(test)
ctrl_k_opens_generalized_palette :: proc(t: ^testing.T) {
	s, app := start_ui(t)
	session.frames(s, 2)
	session.key(s, .K, {.Ctrl})
	session.frames(s, 2)
	testing.expect(t, ui.palette_is_open(&app.palette), "Ctrl+K opens the palette")
	testing.expect_value(t, ui.line_edit_string(&app.palette.field), "")
}

// About Ardoise opens the shared ui.about_modal with built-in What's new (instead of a status bar line).
@(test)
about_opens_shared_about_modal :: proc(t: ^testing.T) {
	s, app := start_ui(t)
	session.frames(s, 2)
	action_run(app, .About)
	session.frames(s, 2)
	testing.expect(t, app.about_open, "about_open is set")
	session.wait_text(s, "What's new")
	session.wait_text(s, "Copy version")
}

@(test)
a_window_shows_a_rex_shell_and_its_echo :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.type_text(s, "echo hel''lo")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "hello") }, "the echo")
	session.frames(s, 2)
	pv := focused_pane(app)
	testing.expect(t, pv != nil && pv.view.rows_built > 0)
	// (the sidebar lists this computer's session)
	local := app.hosts.local
	testing.expect(t, local.model != nil && len(local.model.sessions) == 1, "this computer's model holds its session")
	session.wait_text(s, shown_session(app).name)
}

// The toolkit's debug key reaches the toolkit even while a shell has the keyboard: the pane never sees it.
@(test)
the_debug_key_opens_the_debug_window_over_a_shell :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.key(s, .D, {.Ctrl, .Alt, .Shift})
	session.frames(s, 3)
	testing.expect(t, debug.shown(&app.main.state), "Ctrl+Alt+Shift+D opens the debug window")
}

@(test)
a_split_makes_a_second_pane_that_takes_the_keyboard :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	first := app.focus
	session.key(s, .D, {.Ctrl, .Shift})
	Split_Wait :: struct { app: ^App, first: u32 }
	session.wait_until(s, Split_Wait{app, first}, proc(s: ^session.Session, w: Split_Wait) -> bool {
		t := shown_tab(w.app)
		return t != nil && len(t.panes) == 2 && w.app.focus != 0 && w.app.focus != w.first && shell_ready(s, w.app)
	}, "two panes")
	session.type_text(s, "echo sec''ond")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "second") }, "the echo in the new pane")
}

// A program's title (OSC 0) names its tab: Rex sends it as the block's title_changed.
@(test)
a_program_title_names_its_tab :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.type_text(s, "printf '\\033]0;ardoise-title\\007'; sleep 20")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		t := shown_tab(app)
		return t != nil && tab_label(t) == "ardoise-title"
	}, "the title on the tab")
}

// The program in the foreground is the pane's, and names a tab without a title: Rex sends it as process_changed.
@(test)
the_foreground_program_is_the_panes :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.type_text(s, "sleep 20")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		t := shown_tab(app)
		if t == nil { return false }
		p := tab_pane(t, app.focus)
		return p != nil && p.program == "sleep"
	}, "sleep as the pane's program")
}

@(test)
tabs_open_and_switch :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.key(s, .T, {.Ctrl, .Shift})
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		ss_ := shown_session(app)
		return ss_ != nil && len(ss_.tabs) == 2 && shell_ready(s, app)
	}, "two tabs")
	second := shown_tab(app).id
	session.key(s, .Tab, {.Ctrl})
	session.frames(s, 2)
	testing.expect(t, shown_tab(app).id != second, "the first tab again")
}

@(test)
the_interface_never_waits :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	before := base.blocking_count_here()
	session.type_text(s, "echo x''y")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "xy") }, "the echo")
	session.key(s, .D, {.Ctrl, .Shift})
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { t := shown_tab(app); return t != nil && len(t.panes) == 2 }, "two panes")
	session.frames(s, 5)
	testing.expect_value(t, base.blocking_count_here() - before, 0)
}

// A computer of the host list: its connection over TCP, its sessions in the window, a shell of it typed in; removed
// from the list, it leaves the window.
@(test)
a_host_of_the_list_shows_its_sessions :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	port := 20000 + (os.get_pid() + 7) % 20000
	far := test_rex_start(t, port, "ardoise-rex-far")
	defer test_rex_stop(far)
	// (a session on the far server, made there by its own socket)
	if c, why := rex.control_connect(far.sock, "setup", "0", {}, autostart = false); testing.expect(t, why == "", why) {
		_, ec, em := rex.control_call_wait(c, "session.create", `{"label":"far-session","initial_windows":[{"layout":{"block":{"flavor":"com.superlogical.terminal.shell"}}}]}`, allocator = context.temp_allocator)
		testing.expectf(t, ec == "", "session.create: %s", em)
		rex.control_destroy(c)
	}
	session.wait_until(s, app, shell_ready, "the local shell")
	testing.expect(t, host_add(app, fmt.tprintf("far 127.0.0.1:%d", port)), "the host is asked")
	Far :: proc(app: ^App) -> ^Host {
		for h in hosts_shown(app.hosts) { if h.label == "far" { return h } }
		return nil
	}
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		h := Far(app)
		return h != nil && h.model != nil && len(h.model.sessions) == 1 && h.model.sessions[0].name == "far-session"
	}, "the far host and its session")
	h := Far(app)
	host_show(app, h, h.model.sessions[0].id)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return app.host == Far(app) && shell_ready(s, app) }, "the far shell")
	session.type_text(s, "echo fa''r")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "far") }, "the far echo")
	host_remove(app, h)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return Far(app) == nil && app.host == app.hosts.local }, "the host gone, this computer shown")
}

// Ctrl+Shift+K opens the palette on the sessions (`@`).
@(test)
ctrl_shift_k_opens_the_sessions :: proc(t: ^testing.T) {
	s, app := start_ui(t)
	session.frames(s, 2)
	session.key(s, .K, {.Ctrl, .Shift})
	session.frames(s, 2)
	testing.expect(t, ui.palette_is_open(&app.palette), "Ctrl+Shift+K opens the palette")
	testing.expect_value(t, ui.line_edit_string(&app.palette.field), "@")
}

// Every glyph of the shells' face is one cell wide: a narrow space or a duospace letter would draw a run shorter than
// its cells, its underline and the cursor past its text.
@(test)
the_shells_face_keeps_the_grid :: proc(t: ^testing.T) {
	s, app := start_ui(t)
	session.frames(s, 2)
	if !testing.expect(t, app.term_font != 0, "the shells' face") { return }
	for face in ([]font.Font_Id{app.term_font, app.term_bold, app.term_italic, app.term_bold_italic}) {
		cell := font.text_width(&app.shared.fonts, face, 14, "M")
		for text in ([]string{"i", " ", "l", "opencod", "Desktop  ", "m.,;:|"}) {
			w := font.text_width(&app.shared.fonts, face, 14, text)
			testing.expectf(t, abs(w - cell * f32(len(text))) < 0.5, "%q is %.2f wide, %d cells of %.2f", text, w, len(text), cell)
		}
	}
}

// A tab's right click opens its menu, whose "Close the other tabs" keeps it alone; a middle click closes a tab.
@(test)
tabs_have_a_menu_and_close_on_a_middle_click :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	two :: proc(s: ^session.Session, app: ^App) -> bool { ss_ := shown_session(app); return ss_ != nil && len(ss_.tabs) == 2 }
	one :: proc(s: ^session.Session, app: ^App) -> bool { ss_ := shown_session(app); return ss_ != nil && len(ss_.tabs) == 1 }
	first := shown_tab(app).id
	session.key(s, .T, {.Ctrl, .Shift})
	session.wait_until_with(s, app, two, "a second tab")
	session.click(s, fmt.tprintf("tab%d", first), .Right)
	session.wait_box(s, "mi_3_Close the other tabs")
	session.click(s, "mi_3_Close the other tabs")
	session.wait_until_with(s, app, one, "the other tab closed")
	testing.expect_value(t, shown_session(app).tabs[0].id, first)
	session.key(s, .T, {.Ctrl, .Shift})
	session.wait_until_with(s, app, two, "a second tab again")
	second: u32
	for tab in shown_session(app).tabs { if tab.id != first { second = tab.id } }
	session.click(s, fmt.tprintf("tab%d", second), .Middle)
	session.wait_until_with(s, app, one, "the middle click closed the tab")
	testing.expect_value(t, shown_session(app).tabs[0].id, first)
}

// rex open: another client asks this window's client.url.open; the page opens (headless: noted) and the call ends well.
@(test)
another_client_opens_a_url_here :: proc(t: ^testing.T) {
	s, app, ok := start_live(t)
	if !ok { return }
	session.wait_until(s, app, shell_ready, "the shell's screen")
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return app.conn.ctrl != nil && app.conn.ctrl.client_id != "" }, "this window's client id")
	other, why := rex.control_connect(conn_endpoint(app.conn), "rex", "0", {}, autostart = false)
	if !testing.expect(t, why == "", why) { return }
	defer rex.control_destroy(other)
	Answer :: struct { done: bool, code: string }
	answer := new(Answer, runtime.heap_allocator())
	defer free(answer, runtime.heap_allocator())
	rex.control_call(other, "client.perform", fmt.tprintf(`{{"client_id":%q,"action":"client.url.open","args":{{"url":"https://example.com/sign-in"}},"origin":"cli"}}`, app.conn.ctrl.client_id),
		proc(user: rawptr, _res, ec, _em: string) {
			a := (^Answer)(user)
			a.code = ec != "" ? "failed" : "ok"
			sync.atomic_store(&a.done, true)
		}, answer)
	session.wait_until_with(s, answer, proc(s: ^session.Session, a: ^Answer) -> bool { return sync.atomic_load(&a.done) }, "the call's answer")
	testing.expect_value(t, answer.code, "ok")
	opened := false
	for o in app.opened { if o == "Url:https://example.com/sign-in" { opened = true } }
	testing.expect(t, opened, "the page opens")
}

// A new session asked before the connection is ready (or while it is lost) waits and is made once it is: never lost,
// never made twice (Rex's idempotency_key).
@(test)
a_session_asked_offline_is_made_once :: proc(t: ^testing.T) {
	tr := test_rex_start(t)
	defer test_rex_stop(tr)
	if !tr.has { return }
	c := conn_start({tr.sock}, "far", local = false)
	defer conn_stop(c)
	conn_call_safe(c, "session.create", `{"label":"asked-offline","initial_windows":[{"layout":{"block":{"flavor":"com.superlogical.terminal.shell"}}}]}`)
	probe, why := rex.control_connect(tr.sock, "probe", "0", {}, autostart = false)
	if !testing.expect(t, why == "", why) { return }
	defer rex.control_destroy(probe)
	count := 0
	for tries := 0; tries < 400; tries += 1 {
		res, _, _ := rex.control_call_wait(probe, "session.list", "{}", allocator = context.temp_allocator)
		count = strings.count(res, "asked-offline")
		if count > 0 { break }
		time.sleep(10 * time.Millisecond)
	}
	// (every retry answered: a second session, if any, is made by now)
	for tries := 0; tries < 400 && conn_retries_pending(c) > 0; tries += 1 { time.sleep(10 * time.Millisecond) }
	res, _, _ := rex.control_call_wait(probe, "session.list", "{}", allocator = context.temp_allocator)
	testing.expect_value(t, strings.count(res, "asked-offline"), 1)
}
