package ardoise

// The sessions' switcher (Ctrl+K): the palette opened on `@`, ardoise's source of sessions. Every session of this
// computer (and of the other computers of the settings, once their servers answer), ranked by the palette's search
// and its memory; with a name typed that no session has, its first item makes that session. It answers from what the
// interface holds: no file, no request.

import "core:fmt"
import "core:strings"
import i18n "gt:i18n"
import lucide "gt:lucide"
import "gt:ui"

Palette_Sources :: struct {
	sessions:     ui.Palette_Source,
	sessions_for: u64,   // the model the source last answered for
}

palette_sources_add :: proc(app: ^App) {
	ps := &app.palette_state.sources
	ps.sessions = {
		name = "session", title = i18n.later("Sessions"), prefix = .Go_To, searches = true, remember = true, plain = true, enter = i18n.later("Switch"),
		read = sessions_read, mark = sessions_mark, poll = sessions_poll, act = sessions_act, user = app,
	}
	ui.palette_add(&app.palette, &ps.sessions)
}

palette_open_on :: proc(app: ^App, prefix: ui.Palette_Prefix) {
	ui.palette_open(&app.palette, fmt.tprintf("%c", ui.palette_prefix_char(prefix)))
}

NEW_SESSION_ID :: "new:"
HOST_ID        :: "host:"

@(private = "file")
sessions_read :: proc(p: ^ui.Command_Palette, src: ^ui.Palette_Source, q: ui.Palette_Question) {
	app := (^App)(src.user)
	a: ui.Palette_Answer
	al := ui.palette_answer_allocator(&a)
	items := make([dynamic]ui.Palette_Item, al)
	query := strings.trim_space(q.query)
	exact := false
	if m := app.model; m != nil {
		for &s in m.sessions {
			if strings.equal_fold(s.name, query) { exact = true }
			tabs := len(s.tabs)
			detail: string
			switch {
			case tabs == 0:                detail = i18n.tr("Rex session")
			case tabs == 1 && s.dir != "": detail = fmt.tprintf(i18n.tr("1 tab · %s"), s.dir)
			case tabs == 1:                detail = i18n.tr("1 tab")
			case s.dir != "":              detail = fmt.tprintf(i18n.tr("%d tabs · %s"), tabs, s.dir)
			case:                          detail = fmt.tprintf(i18n.tr("%d tabs"), tabs)
			}
			// (another program's session, Tower's: its name says whose)
			if s.group != "" { detail = fmt.tprintf("%s · %s", s.group, detail) }
			if s.host != "" { detail = fmt.tprintf("%s · %s", s.host, detail) }
			append(&items, ui.palette_item_clone({id = fmt.tprintf("%d", s.id), title = s.name, detail = detail, icon = lucide.LAYERS_2, act = fmt.tprintf("session:%d", s.id)}, al))
		}
	}
	// the other computers of the settings: a window of their own on their sessions
	for h in app.settings.hosts {
		append(&items, ui.palette_item_clone({id = strings.concatenate({HOST_ID, h}, context.temp_allocator), title = h, detail = i18n.tr("Another computer: its sessions in a window of their own"), icon = lucide.SERVER}, al))
	}
	// (a name typed that no session has: its session, made by Enter)
	if query != "" && !exact {
		append(&items, ui.palette_item_clone({id = strings.concatenate({NEW_SESSION_ID, query}, context.temp_allocator), title = fmt.tprintf(i18n.tr("New session “%s”"), query), icon = lucide.FOLDER_PLUS}, al))
	}
	a.items = items[:]
	ui.palette_answer(q, &a)
}

@(private = "file")
sessions_mark :: proc(src: ^ui.Palette_Source, id: string) -> bool {
	app := (^App)(src.user)
	return id == fmt.tprintf("%d", app.session)
}

@(private = "file")
sessions_poll :: proc(p: ^ui.Command_Palette, src: ^ui.Palette_Source) {
	app := (^App)(src.user)
	ps := &app.palette_state.sources
	if app.model_serial != ps.sessions_for {
		ps.sessions_for = app.model_serial
		src.version += 1
	}
}

@(private = "file")
sessions_act :: proc(p: ^ui.Command_Palette, src: ^ui.Palette_Source, c: ui.Palette_Choice) {
	app := (^App)(src.user)
	if strings.has_prefix(c.id, HOST_ID) {
		launch(app, .Attach, app.exe, c.id[len(HOST_ID):])
		return
	}
	if strings.has_prefix(c.id, NEW_SESSION_ID) {
		session_new(app, c.id[len(NEW_SESSION_ID):])
		return
	}
	n: u32
	for ch in c.id { n = n * 10 + u32(ch - '0') }
	session_show(app, n)
}
