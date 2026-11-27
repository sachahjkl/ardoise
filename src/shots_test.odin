package ardoise

// The pictures of the README and the site: the program's own frames, headless (the software renderer), on shells of
// the test's own server. Opt-in: `ardoisetool shots` builds the tests with -define:ARDOISE_SHOTS=<folder> and runs this
// one alone; a plain test run returns at once.

import "core:fmt"
import "core:os"
import "core:testing"
import session "gt:testkit/session"

SHOTS :: #config(ARDOISE_SHOTS, "")

@(private = "file")
save :: proc(s: ^session.Session, name: string) {
	session.frames(s, 4)
	session.advance(s, 600)
	session.save_png(s, name)
	from := session.out_path(s, name)
	data, err := os.read_entire_file_from_path(from, context.temp_allocator)
	if err == nil { _ = os.write_entire_file(fmt.tprintf("%s/%s", SHOTS, name), data) }
}

// What the shots' shells print: colours, styles, a link, a tree of commits; a build's progress in the other pane.
DEMO_LEFT :: `printf '\033[1mardoise\033[0m keeps your shells alive.\n\n\033[33m*\033[0m \033[33m4f1c2e9\033[0m \033[1;32m(HEAD -> master)\033[0m Panes resume from their offset\n\033[33m*\033[0m \033[33m9b07d3a\033[0m The smallest client sizes the pane\n\033[33m*\033[0m \033[33m1e5f8c0\033[0m Snapshots over the protocol\n\n\033[4:3;58:2::229:122:106mcurly\033[0m \033[4:2mdouble\033[0m \033[4:4mdotted\033[0m \033[3mitalic\033[0m \033[9mstruck\033[0m \033[7minverse\033[0m\n\033]8;;https://ardoise.froment.software/\033\\https://ardoise.froment.software/\033]8;;\033\\\n\n\033[31mred\033[0m \033[32mgreen\033[0m \033[33myellow\033[0m \033[34mblue\033[0m \033[35mmagenta\033[0m \033[36mcyan\033[0m 日本語 ✓\n'`
DEMO_RIGHT :: `printf '\033]9;4;1;62\033\\\033]7501;working;id=build;app=make;title=Building\033\\$ make -j16\n  CC   src/pty.o\n  CC   src/vt.o\n  CC   src/termview.o\n  LD   build/ardoise\n\033[1;32mbuild: 62%%\033[0m\n'`

@(test)
shots :: proc(t: ^testing.T) {
	when SHOTS == "" { return }
	_ = os.make_directory_all(SHOTS)
	for light in ([]bool{false, true}) {
		prefs := light ? []string{"--pref", "appearance.mode=light"} : nil
		s, app := start(t, {1280, 760}, prefs)
		session.wait_until(s, app, prompt_shown, "the shell's prompt")
		session.type_text(s, "clear; " + DEMO_LEFT)
		session.key(s, .Return)
		session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "日本語") }, "the demo")
		session.key(s, .D, {.Ctrl, .Shift})
		session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
			t := shown_tab(app)
			return t != nil && len(t.panes) == 2 && prompt_shown(s, app)
		}, "two panes")
		session.type_text(s, "clear; " + DEMO_RIGHT)
		session.key(s, .Return)
		session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool { return pane_says(s, app, "build:") }, "the build's lines")
		session.key(s, .T, {.Ctrl, .Shift})
		session.wait_until_with(s, app, proc(s: ^session.Session, app: ^App) -> bool {
			ss_ := shown_session(app)
			return ss_ != nil && len(ss_.tabs) == 2 && prompt_shown(s, app)
		}, "a second tab")
		session.key(s, .Tab, {.Ctrl})
		session.frames(s, 4)
		save(s, light ? "main-light.png" : "main.png")
		if !light {
			session.key(s, .K, {.Ctrl})
			session.frames(s, 3)
			save(s, "sessions.png")
			session.key(s, .Escape)
		}
	}
}
