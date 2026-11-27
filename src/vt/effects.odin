package vt

// A terminal's effects as Odin procedures: what a program asks of its terminal that the library leaves to its embedder
// (an answer to write back, a title, a folder, the clipboard, a notification, a progress, a program's status, a prompt's
// mark, a held output, a sequence the library does not know, the colour scheme and the size asked). Each runs on the
// thread that writes into the terminal, during that write, with whatever lock guards it: it does little, and posts the
// rest. A nil procedure: the library's default (most often: nothing).

import "base:runtime"

Effects :: struct {
	user:            rawptr,
	write_pty:       proc(user: rawptr, data: []u8),           // the terminal's answers to the program (reports, DA)
	bell:            proc(user: rawptr),
	title_changed:   proc(user: rawptr, title: string),
	pwd_changed:     proc(user: rawptr, pwd: string),          // OSC 7: a file:// address, as the program said it
	// OSC 52 and its kin: the text to put on the clipboard. False: refused.
	clipboard_write: proc(user: rawptr, location: Clipboard_Location, text: string) -> bool,
	notification:    proc(user: rawptr, title, body: string),  // OSC 9, OSC 777
	progress:        proc(user: rawptr, state: Terminal_Progress_State, percent: int),   // OSC 9;4 (percent -1: none)
	program_status:  proc(user: rawptr, s: ^Terminal_Program_Status),   // OSC 7501
	semantic_prompt: proc(user: rawptr, e: ^Terminal_Semantic_Prompt),  // OSC 133
	render_hold:     proc(user: rawptr, held: bool),           // mode 2026
	unknown:         proc(user: rawptr, s: ^Terminal_Unknown_Sequence),   // an OSC or APC the library leaves (OSC 7577)
	color_scheme:    proc(user: rawptr) -> (scheme: Color_Scheme, ok: bool),   // CSI ? 996 n
	size:            proc(user: rawptr) -> (s: Size_Report_Size, ok: bool),   // XTWINOPS, mode 2048
	xtversion:       string,   // what XTVERSION answers ("ardoise 0.1.0"; "": the library's)
}

// Installs `e` on `t`: the library calls back the procedures it has. `e` must outlive the terminal (or the next install).
effects_install :: proc(t: Terminal, e: ^Effects) {
	terminal_set(t, TERMINAL_OPT_USERDATA, e)
	set :: proc(t: Terminal, option: Terminal_Option, on: bool, fn: rawptr) {
		terminal_set(t, option, on ? fn : nil)
	}
	set(t, TERMINAL_OPT_WRITE_PTY, e.write_pty != nil, rawptr(fx_write_pty))
	set(t, TERMINAL_OPT_BELL, e.bell != nil, rawptr(fx_bell))
	set(t, TERMINAL_OPT_TITLE_CHANGED, e.title_changed != nil, rawptr(fx_title))
	set(t, TERMINAL_OPT_PWD_CHANGED, e.pwd_changed != nil, rawptr(fx_pwd))
	set(t, TERMINAL_OPT_CLIPBOARD_WRITE, e.clipboard_write != nil, rawptr(fx_clipboard_write))
	set(t, TERMINAL_OPT_DESKTOP_NOTIFICATION, e.notification != nil, rawptr(fx_notification))
	set(t, TERMINAL_OPT_PROGRESS_REPORT, e.progress != nil, rawptr(fx_progress))
	set(t, TERMINAL_OPT_PROGRAM_STATUS, e.program_status != nil, rawptr(fx_program_status))
	set(t, TERMINAL_OPT_SEMANTIC_PROMPT, e.semantic_prompt != nil, rawptr(fx_semantic_prompt))
	set(t, TERMINAL_OPT_RENDER_HOLD, e.render_hold != nil, rawptr(fx_render_hold))
	set(t, TERMINAL_OPT_UNKNOWN_SEQUENCE, e.unknown != nil, rawptr(fx_unknown))
	set(t, TERMINAL_OPT_COLOR_SCHEME, e.color_scheme != nil, rawptr(fx_color_scheme))
	set(t, TERMINAL_OPT_SIZE, e.size != nil, rawptr(fx_size))
	set(t, TERMINAL_OPT_XTVERSION, e.xtversion != "", rawptr(fx_xtversion))
}

// The terminal's title now ("": none). Valid until the terminal next changes.
title_of :: proc(t: Terminal) -> string {
	s: String
	if terminal_get(t, TERMINAL_DATA_TITLE, &s) != SUCCESS { return "" }
	return text(s)
}

// The folder the program said it is in (OSC 7) ("": none). Valid until the terminal next changes.
pwd_of :: proc(t: Terminal) -> string {
	s: String
	if terminal_get(t, TERMINAL_DATA_PWD, &s) != SUCCESS { return "" }
	return text(s)
}

// Whether a mode is set (vt.MODE_BRACKETED_PASTE, mode_new(2026, false)).
mode_is :: proc(t: Terminal, m: Mode) -> bool {
	c := Terminal_Mode_Config{mode = m}
	if terminal_get(t, TERMINAL_DATA_MODE, &c) != SUCCESS { return false }
	return c.value
}

@(private = "file") fx :: proc "contextless" (user: rawptr) -> ^Effects { return (^Effects)(user) }

@(private = "file")
fx_write_pty :: proc "c" (t: Terminal, user: rawptr, data: [^]u8, n: uint) {
	context = runtime.default_context()
	e := fx(user)
	e.write_pty(e.user, data[:n])
}

@(private = "file")
fx_bell :: proc "c" (t: Terminal, user: rawptr) {
	context = runtime.default_context()
	e := fx(user)
	e.bell(e.user)
}

@(private = "file")
fx_title :: proc "c" (t: Terminal, user: rawptr) {
	context = runtime.default_context()
	e := fx(user)
	e.title_changed(e.user, title_of(t))
}

@(private = "file")
fx_pwd :: proc "c" (t: Terminal, user: rawptr) {
	context = runtime.default_context()
	e := fx(user)
	e.pwd_changed(e.user, pwd_of(t))
}

@(private = "file")
fx_clipboard_write :: proc "c" (t: Terminal, user: rawptr, w: ^Clipboard_Write) {
	context = runtime.default_context()
	e := fx(user)
	text_ := ""
	for i in 0 ..< int(w.contents_len) {
		c := ([^]Clipboard_Content)(w.contents)[i]
		mime := text(c.mime)
		if mime == "" || mime == "text/plain" || mime == "text/plain;charset=utf-8" { text_ = text(c.data); break }
	}
	reply := sized(Clipboard_Write_Reply)
	reply.result = e.clipboard_write(e.user, w.location, text_) ? CLIPBOARD_WRITE_RESULT_SUCCESS : CLIPBOARD_WRITE_RESULT_DENIED
	w.reply(w, &reply)
}

@(private = "file")
fx_notification :: proc "c" (t: Terminal, user: rawptr, n: ^Terminal_Desktop_Notification) {
	context = runtime.default_context()
	e := fx(user)
	e.notification(e.user, text(n.title), text(n.body))
}

@(private = "file")
fx_progress :: proc "c" (t: Terminal, user: rawptr, r: ^Terminal_Progress_Report) {
	context = runtime.default_context()
	e := fx(user)
	e.progress(e.user, r.state, int(r.progress))
}

@(private = "file")
fx_program_status :: proc "c" (t: Terminal, user: rawptr, s: ^Terminal_Program_Status) {
	context = runtime.default_context()
	e := fx(user)
	e.program_status(e.user, s)
}

@(private = "file")
fx_semantic_prompt :: proc "c" (t: Terminal, user: rawptr, p: ^Terminal_Semantic_Prompt) {
	context = runtime.default_context()
	e := fx(user)
	e.semantic_prompt(e.user, p)
}

@(private = "file")
fx_render_hold :: proc "c" (t: Terminal, user: rawptr, held: bool) {
	context = runtime.default_context()
	e := fx(user)
	e.render_hold(e.user, held)
}

@(private = "file")
fx_unknown :: proc "c" (t: Terminal, user: rawptr, s: ^Terminal_Unknown_Sequence) {
	context = runtime.default_context()
	e := fx(user)
	e.unknown(e.user, s)
}

@(private = "file")
fx_color_scheme :: proc "c" (t: Terminal, user: rawptr, out: ^Color_Scheme) -> bool {
	context = runtime.default_context()
	e := fx(user)
	scheme, ok := e.color_scheme(e.user)
	if ok { out^ = scheme }
	return ok
}

@(private = "file")
fx_size :: proc "c" (t: Terminal, user: rawptr, out: ^Size_Report_Size) -> bool {
	context = runtime.default_context()
	e := fx(user)
	s, ok := e.size(e.user)
	if ok { out^ = s }
	return ok
}

@(private = "file")
fx_xtversion :: proc "c" (t: Terminal, user: rawptr) -> String {
	return string_of(fx(user).xtversion)
}
