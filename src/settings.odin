package ardoise

// The preferences: one registry (gt:config). The user's file is $XDG_CONFIG_HOME/FromentSoftware/Ardoise/prefs;
// `--pref name=value` overrides it for one run. The look, the text, the scrolling, the input, the delays, the rendering,
// the keys, the updates and the messages are the toolkit's standard settings (prefs_page.standard_register); ardoise adds
// its own after them. Each one here has its line in docs/configuration.md (settings_test.odin checks it).

import "core:os"
import "core:strings"
import config "gt:config"
import i18n "gt:i18n"
import "gt:platform"
import prefs_page "gt:prefs_page"
import "gt:ui"

TERM_SIZE_PREF     :: "terminal.font_size"
LINE_HEIGHT_PREF   :: "terminal.line_height"
SCROLLBACK_PREF    :: "terminal.scrollback"
BLINK_PREF         :: "terminal.cursor_blink"
LIGATURES_PREF     :: "terminal.ligatures"
COPY_SELECT_PREF   :: "terminal.copy_on_select"
DIM_PREF           :: "terminal.dim_inactive"
SHELL_PREF         :: "terminal.shell"
RESUME_PREF        :: "sessions.resume_programs"
HOSTS_PREF         :: "sessions.hosts"
CLIPBOARD_PREF     :: "terminal.clipboard_write"

@(private = "file")
standard_defaults :: proc() -> prefs_page.Standard_Defaults {
	d := prefs_page.STANDARD_DEFAULTS
	d.theme, d.app_name = THEME_TERMINAL.name, APP_TITLE
	return d
}

// Registered in English before the language is known: the settings page translates them where it shows them.
PREF_DEFS := [?]config.Def{
	{name = TERM_SIZE_PREF, title = i18n.later("Text size of the shells"), description = i18n.later("The size of the shells' text, in points. Ctrl and the wheel, or Ctrl+= and Ctrl+-, zoom a pane alone."), kind = .Float, default = {f = 14}, min = 6, max = 48, bounded = true, tags = {"font", "zoom", "size", "points"}},
	{name = LINE_HEIGHT_PREF, title = i18n.later("Line height"), description = i18n.later("The height of a row of the shells, times the face's own."), kind = .Float, default = {f = 1.0}, min = 0.8, max = 2, bounded = true, tags = {"spacing", "leading", "rows"}},
	{name = SCROLLBACK_PREF, title = i18n.later("History"), description = i18n.later("The lines a pane keeps above its screen. The server keeps them, and a window that attaches gets them all."), kind = .Int, default = {i = 10000}, min = 100, max = 1000000, bounded = true, tags = {"scrollback", "history", "lines", "buffer"}},
	{name = BLINK_PREF, title = i18n.later("Blinking cursor"), description = i18n.later("The cursor blinks when the program asks for it."), kind = .Bool, default = {b = true}, tags = {"cursor", "blink", "caret"}},
	{name = LIGATURES_PREF, title = i18n.later("Ligatures"), description = i18n.later("The face's ligatures (=> and != drawn as one sign). Off: each cell its own letter."), kind = .Bool, default = {b = false}, tags = {"ligatures", "font", "glyphs"}},
	{name = COPY_SELECT_PREF, title = i18n.later("Copy what is selected"), description = i18n.later("A selection made with the pointer goes to the clipboard at once."), kind = .Bool, default = {b = false}, tags = {"copy", "selection", "clipboard", "x11"}},
	{name = DIM_PREF, title = i18n.later("Dim the other panes"), description = i18n.later("The panes without the keyboard are drawn a little darker."), kind = .Bool, default = {b = true}, tags = {"dim", "inactive", "split", "focus"}},
	{name = CLIPBOARD_PREF, title = i18n.later("Programs may write the clipboard"), description = i18n.later("A program puts text on the clipboard with OSC 52 (over ssh too). Reading the clipboard is never allowed."), kind = .Bool, default = {b = true}, tags = {"osc 52", "clipboard", "copy", "remote"}},
	{name = SHELL_PREF, title = i18n.later("Shell"), description = i18n.later("The program of a new pane, with its arguments (empty: your account's shell; PowerShell on Windows)."), kind = .String, default = {s = ""}, tags = {"shell", "bash", "zsh", "fish", "powershell", "command"}},
	{name = RESUME_PREF, title = i18n.later("Programs that come back"), description = i18n.later("The programs that may start again by themselves after the server restarts, one name a line (OSC 7577). None by default."), kind = .String, default = {s = ""}, tags = {"resume", "restore", "osc 7577", "restart", "trust"}},
	{name = HOSTS_PREF, title = i18n.later("Other computers"), description = i18n.later("The computers whose sessions Ctrl+K lists, one ssh://user@host a line. Each needs ardoise installed and your SSH key."), kind = .String, default = {s = ""}, tags = {"ssh", "remote", "hosts", "servers"}},
	{name = "window.width", title = i18n.later("Width"), description = i18n.later("The window's width at its first start, in logical pixels."), kind = .Int, default = {i = 1100}, min = 320, max = 6000, bounded = true, value_kind = .Length, unit = .Pixel, tags = {"size", "window"}},
	{name = "window.height", title = i18n.later("Height"), description = i18n.later("The window's height at its first start, in logical pixels."), kind = .Int, default = {i = 700}, min = 240, max = 6000, bounded = true, value_kind = .Length, unit = .Pixel, tags = {"size", "window"}},
}

// The values the program reads, copied out of the registry (prefs_read).
Settings :: struct {
	term_size:    f32,
	line_height:  f32,
	scrollback:   int,
	blink:        bool,
	ligatures:    bool,
	copy_select:  bool,
	dim:          bool,
	clipboard:    bool,
	shell:        string,          // owned
	resume:       [dynamic]string, // owned
	hosts:        [dynamic]string, // owned
	look:         prefs_page.Appearance,
	size:         [2]int,
	system_title: bool,
	messages:     ui.Announce_Mode,
}

prefs_file :: proc(allocator := context.temp_allocator) -> string {
	return strings.concatenate({platform.user_dir(.Config, APP_FOLDER, context.temp_allocator), "/prefs"}, allocator)
}

themes_file :: proc(allocator := context.temp_allocator) -> string {
	return strings.concatenate({platform.user_dir(.Config, APP_FOLDER, context.temp_allocator), "/themes.txt"}, allocator)
}

palette_choices_path :: proc(allocator := context.temp_allocator) -> string {
	return strings.concatenate({platform.user_dir(.State, APP_FOLDER, context.temp_allocator), "/palette_choices.txt"}, allocator)
}

views_path :: proc(allocator := context.temp_allocator) -> string {
	return strings.concatenate({platform.user_dir(.State, APP_FOLDER, context.temp_allocator), "/views.txt"}, allocator)
}

// The server's state folder: its sessions on disk (shellserver's state.json).
server_state_dir :: proc(allocator := context.allocator) -> string {
	// (a test's server keeps its sessions in its own folder, never in the person's)
	if dir := os.get_env("ARDOISE_RUNTIME_DIR", context.temp_allocator); dir != "" { return strings.clone(dir, allocator) }
	return strings.clone(platform.user_dir(.State, APP_FOLDER, context.temp_allocator), allocator)
}

prefs_open :: proc(p: ^config.Prefs, args: []string, read_file := true, descriptions := context.allocator) -> (rest: [dynamic]string, problems: [dynamic]string) {
	p^ = config.prefs_make()
	prefs_page.standard_register(p, prefs_page.STANDARD_ALL, standard_defaults(), descriptions)
	config.register(p, PREF_DEFS[:])
	prefs_page.changelog_register(p)
	file_problems: [dynamic]string
	if read_file { _, file_problems = config.load_file(p, prefs_file(), .User) }
	rest, problems = config.apply_args(p, args, context.temp_allocator)
	append(&problems, ..file_problems[:])
	return
}

prefs_read :: proc(p: ^config.Prefs, allocator := context.allocator) -> (s: Settings) {
	s.term_size = f32(config.float_of(p, TERM_SIZE_PREF))
	s.line_height = f32(config.float_of(p, LINE_HEIGHT_PREF))
	s.scrollback = int(config.int_of(p, SCROLLBACK_PREF))
	s.blink = config.bool_of(p, BLINK_PREF)
	s.ligatures = config.bool_of(p, LIGATURES_PREF)
	s.copy_select = config.bool_of(p, COPY_SELECT_PREF)
	s.dim = config.bool_of(p, DIM_PREF)
	s.clipboard = config.bool_of(p, CLIPBOARD_PREF)
	s.shell = strings.clone(config.string_of(p, SHELL_PREF), allocator)
	s.resume = lines_of(config.string_of(p, RESUME_PREF), allocator)
	s.hosts = lines_of(config.string_of(p, HOSTS_PREF), allocator)
	s.look = prefs_page.appearance_read(p, allocator)
	s.system_title = config.bool_of(p, prefs_page.SYSTEM_TITLE_PREF)
	s.size = {int(config.int_of(p, "window.width")), int(config.int_of(p, "window.height"))}
	s.messages = prefs_page.announce_mode(p)
	return
}

@(private = "file")
lines_of :: proc(text: string, allocator := context.allocator) -> [dynamic]string {
	out := make([dynamic]string, allocator)
	for line in strings.split_lines(text, context.temp_allocator) {
		l := strings.trim_space(line)
		if l != "" { append(&out, strings.clone(l, allocator)) }
	}
	return out
}

settings_free :: proc(s: ^Settings) {
	prefs_page.appearance_destroy(&s.look)
	delete(s.shell)
	for x in s.resume { delete(x) }
	delete(s.resume)
	for x in s.hosts { delete(x) }
	delete(s.hosts)
	s^ = {}
}
