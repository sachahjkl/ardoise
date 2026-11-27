package ardoise

// A pane in the window: its screen (termview's source over gt:vt), its view, and what the server said of its size.
// Made when a pane of the session shown is to be drawn, attached at once (its snapshot, then its stream), detached
// and freed when it is not shown any more and no reader holds it.

import "base:runtime"
import "core:fmt"
import "core:sync"
import ss "shellserver"
import termview "termview"

Pane_View :: struct {
	id:        u32,
	conn:      ^Conn,
	screen:    termview.Screen,
	view:      termview.View,
	attached:  bool,
	gone:      bool,        // detached: freed once no reader holds it (holds = 0)
	holds:     int,         // (atomic) the reader's holds
	offset:    u64,         // (atomic) the stream's bytes fed so far
	loaded:    bool,        // (atomic) its snapshot came
	size_cols, size_rows: int,   // (atomic) the pane's size as the server last said it
	size_sent: ss.Size,     // the grid this window last gave
}

// (under the connection's lock) A pane's view, made and attached with `size` when it has none.
pane_view_attach :: proc(c: ^Conn, id: u32, size: ss.Size) -> ^Pane_View {
	if pv := c.panes[id]; pv != nil { return pv }
	context.allocator = runtime.heap_allocator()
	pv := new(Pane_View)
	pv.id, pv.conn = id, c
	pv.size_cols, pv.size_rows = int(size.cols), int(size.rows)
	termview.screen_init(&pv.screen, int(size.cols), int(size.rows))
	pv.screen.user = pv
	pv.screen.on_write = proc(user: rawptr, bytes: string) {
		pv := (^Pane_View)(user)
		conn_input(pv.conn, pv.id, bytes)
	}
	pv.screen.on_resize = proc(user: rawptr, cols, rows: int, cell: [2]int) {
		pv := (^Pane_View)(user)
		s := ss.Size{cols = u16(cols), rows = u16(rows), cell_w = u16(cell.x), cell_h = u16(cell.y)}
		if s == pv.size_sent { return }
		pv.size_sent = s
		conn_size(pv.conn, pv.id, s)
	}
	termview.init(&pv.view, termview.screen_source(&pv.screen), int(size.cols), int(size.rows))
	pv.size_sent = size
	pv.attached = true
	c.panes[id] = pv
	pane_attach_send(c, pv, resume = false)
	return pv
}

// The attach request: from the pane's offset when it had a stream (a link that came back), else a snapshot.
pane_attach_send :: proc(c: ^Conn, pv: ^Pane_View, resume: bool) {
	s := pv.size_sent
	from := ""
	if resume && sync.atomic_load(&pv.loaded) { from = fmt.tprintf(`,"from":%d`, sync.atomic_load(&pv.offset)) }
	conn_call(c, "pane.attach", fmt.tprintf(`{{"pane":%d,"cols":%d,"rows":%d,"cell_w":%d,"cell_h":%d%s}}`, pv.id, s.cols, s.rows, s.cell_w, s.cell_h, from))
}

// (under the connection's lock, the interface's) The pane leaves the window: its stream stops; it is freed once the
// reader lets it go (pane_views_reap).
pane_view_detach :: proc(c: ^Conn, pv: ^Pane_View) {
	if pv.gone { return }
	pv.gone = true
	delete_key(&c.panes, pv.id)
	append(&c.graveyard, pv)
	conn_call(c, "pane.detach", fmt.tprintf(`{{"pane":%d}}`, pv.id))
}

// The reader's hold on a pane while it feeds it: a pane detached meanwhile waits for it to be freed.
pane_hold :: proc(c: ^Conn, id: u32) -> ^Pane_View {
	sync.lock(&c.lock)
	defer sync.unlock(&c.lock)
	pv := c.panes[id]
	if pv != nil { sync.atomic_add(&pv.holds, 1) }
	return pv
}

pane_unhold :: proc(pv: ^Pane_View) { sync.atomic_sub(&pv.holds, 1) }

pane_view_free :: proc(pv: ^Pane_View) {
	termview.destroy(&pv.view)
	termview.screen_destroy(&pv.screen)
	free(pv, runtime.heap_allocator())
}
