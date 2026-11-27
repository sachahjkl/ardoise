package ardoise

// The program's own panel in the toolkit's debug window (Ctrl+Alt+Shift+D, gt:debug): the connection, the session
// shown, the panes and their streams. It reads only what the interface's thread holds already: no system call.

import "core:sync"
import debug "gt:debug"

debug_panel_register :: proc(app: ^App) {
	debug.panel(&app.main.state, "Ardoise", debug_panel, app)
}

@(private = "file")
debug_panel :: proc(app: ^App) {
	c := app.conn
	if c == nil { return }
	if debug.section("Server") {
		debug.watch("state", sync.atomic_load(&c.state))
		debug.watch("models", app.model_serial)
		debug.watch("session shown", app.session)
		debug.watch("pane with the keyboard", app.focus)
	}
	if debug.section("Panes") {
		sync.lock(&c.lock)
		defer sync.unlock(&c.lock)
		debug.watch("attached", len(c.panes))
		debug.watch("waiting to be freed", len(c.graveyard))
		if pv := c.panes[app.focus]; pv != nil {
			debug.watch("bytes", sync.atomic_load(&pv.offset))
			debug.watch("size", [2]int{sync.atomic_load(&pv.size_cols), sync.atomic_load(&pv.size_rows)})
			debug.watch("rows built", pv.view.rows_built)
			debug.watch("rows recorded", pv.view.rows_recorded)
			debug.watch("pictures taken", pv.view.refreshes)
		}
	}
}
