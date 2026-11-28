package ardoise

// The window on a real server, headless (the software renderer): a server of the test's own folder in a thread, the
// window's connection to it, a shell's prompt drawn, a key's echo, a split. The person's sessions are never touched:
// ARDOISE_RUNTIME_DIR names the test's folder.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "core:time"
import base "gt:base"
import host "gt:host"
import "gt:testkit"
import session "gt:testkit/session"
import ss "shellserver"
import termview "termview"

when ODIN_OS == .Windows {
	@(private = "file", rodata) TEST_SHELL := [?]string{"cmd.exe", "/Q", "/K", "prompt ardoise:~/work$ "}
	@(private = "file", rodata) TEST_ENV := [?]string{}
} else {
	@(private = "file", rodata) TEST_SHELL := [?]string{"/bin/sh"}
	@(private = "file", rodata) TEST_ENV := [?]string{"PS1=\x1b[1;33mardoise\x1b[0m:\x1b[34m~/work\x1b[0m$ ", "ENV=", "LANG=C.UTF-8"}
}

Test_Server :: struct { opts: ss.Server_Options, th: ^thread.Thread }

// A server in the test's own folder, its shells /bin/sh with a prompt of their own.
test_server :: proc(t: ^testing.T) -> ^Test_Server {
	context.allocator = runtime.heap_allocator()
	dir := testkit.temp_folder(t, "ardoise")
	os.set_env(ss.RUNTIME_ENV, dir)
	ts := new(Test_Server)
	ts.opts = {dir = dir, program = APP_NAME, version = APP_VERSION, vt_commit = VT_COMMIT, shell = TEST_SHELL[:], env = TEST_ENV[:]}
	ts.th = thread.create_and_start_with_poly_data(ts, proc(ts: ^Test_Server) { ss.serve(ts.opts) })
	began := time.tick_now()
	for time.tick_since(began) < 10 * time.Second {
		if l, ok := ss.connect(dir); ok { ss.link_destroy(l); break }
		time.sleep(2 * time.Millisecond)
	}
	return ts
}

// A server whose thread starts, not waited for (the cold start of a bench).
test_server_async :: proc(t: ^testing.T) -> ^Test_Server {
	context.allocator = runtime.heap_allocator()
	dir := testkit.temp_folder(t, "ardoise")
	os.set_env(ss.RUNTIME_ENV, dir)
	ts := new(Test_Server)
	ts.opts = {dir = dir, program = APP_NAME, version = APP_VERSION, vt_commit = VT_COMMIT, shell = TEST_SHELL[:], env = TEST_ENV[:]}
	ts.th = thread.create_and_start_with_poly_data(ts, proc(ts: ^Test_Server) { ss.serve(ts.opts) })
	return ts
}

test_server_stop :: proc(ts: ^Test_Server) {
	if c, why := ss.client_connect(ts.opts.dir, {client = "test"}, {}); why == "" {
		ss.client_call(c, "server.stop")
		thread.join(ts.th)
		ss.client_destroy(c)
	}
	thread.destroy(ts.th)
	free(ts, runtime.heap_allocator())
}

test_prefs :: proc(prefs: []string) -> []string {
	out := make([dynamic]string, 0, len(prefs) + 2, context.temp_allocator)
	append(&out, "--pref", "appearance.mode=dark")
	append(&out, ..prefs)
	return out[:]
}

start :: proc(t: ^testing.T, size := [2]int{1000, 640}, prefs: []string = nil, loc := #caller_location) -> (s: ^session.Session, app: ^App) {
	context.allocator = runtime.heap_allocator()
	ts := test_server(t)
	conn := conn_start("")
	app = app_open({conn = conn, headless = true, size = size, pref_args = test_prefs(prefs)})
	if !testing.expect(t, app != nil, "ardoise opens", loc = loc) { session.stop_test(t, "no application", loc) }
	Closing :: struct { app: ^App, ts: ^Test_Server }
	cl := new(Closing)
	cl^ = {app, ts}
	testing.cleanup(t, proc(p: rawptr) {
		cl := (^Closing)(p)
		app_close(cl.app)
		test_server_stop(cl.ts)
		free(cl, runtime.heap_allocator())
	}, cl)
	s = session.attach(t, {win = app.main.win, state = &app.main.state, renderer = &app.shared.r, user = app, allocator = context.allocator,
		frame = proc(user: rawptr) { host.host_frame(&(^App)(user).main) }}, loc)
	return
}

// The pane with the keyboard has its screen, and its text says `what`.
pane_says :: proc(s: ^session.Session, app: ^App, what: string) -> bool {
	pv := focused_pane(app)
	if pv == nil || !sync.atomic_load(&pv.loaded) { return false }
	return strings.contains(termview.screen_text(&pv.screen, context.temp_allocator), what)
}

prompt_shown :: proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "ardoise:") }

@(test)
a_window_shows_a_shell_and_its_echo :: proc(t: ^testing.T) {
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	session.type_text(s, ODIN_OS == .Windows ? "echo hel^lo" : "echo hel''lo")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "hello\n") }, "the echo")
	// the frame drew the pane's rows: its view built them
	session.frames(s, 2)
	pv := focused_pane(app)
	testing.expect(t, pv != nil && pv.view.rows_built > 0)
}

@(test)
a_split_makes_a_second_pane_that_takes_the_keyboard :: proc(t: ^testing.T) {
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	first := app.focus
	session.key(s, .D, {.Ctrl, .Shift})
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		t := shown_tab(app)
		return t != nil && len(t.panes) == 2 && app.focus != 0 && prompt_shown(s, app)
	}, "two panes")
	testing.expect(t, app.focus != first, "the new pane has the keyboard")
	session.type_text(s, ODIN_OS == .Windows ? "echo sec^ond" : "echo sec''ond")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "second") }, "the echo in the new pane")
}

// A new tab: Ctrl+Shift+T; Ctrl+Tab goes back to the first.
@(test)
tabs_open_and_switch :: proc(t: ^testing.T) {
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	session.key(s, .T, {.Ctrl, .Shift})
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		ss_ := shown_session(app)
		return ss_ != nil && len(ss_.tabs) == 2 && prompt_shown(s, app)
	}, "two tabs")
	second := shown_tab(app).id
	session.key(s, .Tab, {.Ctrl})
	session.frames(s, 2)
	testing.expect(t, shown_tab(app).id != second, "the first tab again")
}

// The start's order, the budget's structural test: the server is asked before the window opens (main and start both
// start the connection first).
@(test)
the_server_is_asked_before_the_window :: proc(t: ^testing.T) {
	trace_mark(.Process)
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	asked, _ := trace_at(.Server_Asked)
	up, has_up := trace_at(.Server_Up)
	testing.expect(t, has_up, "the server answered")
	testing.expectf(t, asked <= up, "asked at %.2f ms, answered at %.2f ms", asked, up)
}

// No call that waits on the system on the interface's thread, through a prompt, a key's echo and a split (the
// toolkit's base.blocking counts them with TOOLKIT_BLOCKING_CHECK, which the check sets).
@(test)
the_interface_never_waits :: proc(t: ^testing.T) {
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	before := base.blocking_count_here()
	session.type_text(s, ODIN_OS == .Windows ? "echo x^y" : "echo x''y")
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "xy") }, "the echo")
	session.key(s, .D, {.Ctrl, .Shift})
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { t := shown_tab(app); return t != nil && len(t.panes) == 2 }, "two panes")
	session.frames(s, 5)
	testing.expect_value(t, base.blocking_count_here() - before, 0)
}

// The kitty keyboard protocol: a program that pushes its flags (CSI > 1 u, disambiguate) gets Escape as CSI 27 u, not
// a lone ESC; the window encodes it from the flags its screen holds.
@(test)
keys_follow_the_kitty_protocol :: proc(t: ^testing.T) {
	when ODIN_OS == .Windows { return }   // (uses bash read -rs -t -d; kitty encoding itself is tested in src/vt and src/termview)
	s, app := start(t)
	session.wait_until(s, app, prompt_shown, "the shell's prompt")
	// (explicit bash: /bin/sh on Debian/Ubuntu is dash, where read -rs -t -d fails and pops the flags immediately)
	session.type_text(s, `bash -c 'printf "\033[>1u"; read -rs -t 5 -d u k; printf "\033[<u"; echo "K:${k#?}u"'`)
	session.key(s, .Return)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
		pv := focused_pane(app)
		return pv != nil && termview.screen_kitty_flags(&pv.screen) != 0
	}, "the program's kitty flags")
	session.key(s, .Escape)
	session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "K:[27u") }, "Escape as CSI 27 u")
}

_ :: fmt
