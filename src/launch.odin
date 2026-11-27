package ardoise

// What starts another program or speaks to the desktop: a page of the site or a link of a shell, a folder in the file
// manager, a new ardoise, a notification. Each may wait (a portal asked, a process spawned, D-Bus): a task of the pool
// does it, never the interface's thread, and a failure comes back to the status. Headless (the tests), nothing starts:
// what would have is noted in `app.opened`.

import "base:runtime"
import "core:fmt"
import "core:strings"
import host "gt:host"
import i18n "gt:i18n"
import "gt:platform"
import setup "gt:setup"
import tasks "gt:tasks"
import "gt:ui"

Launch_Kind :: enum u8 {
	Url,          // a page or a link in the program that opens it
	Folder,       // a folder in the file manager
	New_Window,   // ardoise again
	Notify,       // a notification of the desktop (`path`: its title, `id`: its text)
	Attach,       // a window of its own on another computer's sessions (`path`: this program, `id`: ssh://user@host)
}

@(private = "file")
Launch :: struct {
	app:      ^App,
	kind:     Launch_Kind,
	path:     string,   // owned
	id:       string,   // owned
	headless: bool,
}

launch :: proc(app: ^App, kind: Launch_Kind, path: string, id := "") {
	context.allocator = runtime.heap_allocator()
	if app.headless { append(&app.opened, fmt.aprintf("%v:%s", kind, path)) }
	l := new(Launch)
	l^ = {app = app, kind = kind, path = strings.clone(path), id = strings.clone(id), headless = app.headless}
	if !tasks.add(&app.pool, launch_run, l) { launch_free(l) }
}

@(private = "file")
launch_run :: proc(data: rawptr) {
	l := (^Launch)(data)
	ok := true
	if !l.headless {
		switch l.kind {
		case .Url:        ok = platform.open_url(l.path)
		case .Folder:     ok = platform.open_path(l.path)
		case .New_Window: ok = setup.launch(l.path)
		case .Notify:     _, ok = platform.notify(l.app.main.win, {title = l.path, body = l.id})
		case .Attach:     ok = setup.launch(l.path, {"attach", l.id})
		}
	}
	if ok || !ui.post(&l.app.main.state, launch_failed, l) { launch_free(l) }
}

@(private = "file")
launch_failed :: proc(data: rawptr, _: u64) {
	l := (^Launch)(data)
	defer launch_free(l)
	app := l.app
	switch l.kind {
	case .Url:        say(app, i18n.tr("Nothing opens %s"), l.path)
	case .Folder:     say(app, i18n.tr("No file manager opens %s"), l.path)
	case .New_Window: say(app, i18n.tr("No window could be started"))
	case .Attach:     say(app, i18n.tr("No window could be started"))
	case .Notify:
	}
	host.host_settle(&app.main)
}

@(private = "file")
launch_free :: proc(l: ^Launch) {
	context.allocator = runtime.heap_allocator()
	delete(l.path)
	delete(l.id)
	free(l)
}
