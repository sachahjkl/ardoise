package shellserver

// The server's model: sessions of tabs, a tab a tree of panes. The server's lock guards it; a pane's own lock guards its
// terminal, its offset and its attached clients. Order: the server's lock, then a pane's, then a client's queue.

import "core:strings"
import "core:sync"
import pty "../pty"
import vt "../vt"

Axis :: enum u8 { Right, Down }   // a split: the second pane right of the first, or under it

// A node of a tab's layout: a pane, or a split of two nodes.
Node :: struct {
	pane:  u32,       // a leaf: its pane (0: a split)
	axis:  Axis,
	ratio: f32,       // the first's share (0.1 .. 0.9)
	a, b:  ^Node,
}

Tab :: struct {
	id:     u32,
	title:  string,   // given by the person ("": the active pane's)
	root:   ^Node,
	active: u32,      // the pane with the keyboard
}

Session :: struct {
	id:     u32,
	name:   string,
	dir:    string,   // where its new panes start, unless a pane says another folder
	group:  string,   // the program whose sessions these are ("": the person's; Tower's per project: "tower")
	tabs:   [dynamic]^Tab,
	active: u32,      // the tab shown
}

// What a program says of its state (OSC 7501): one record per id; the pane shows the most urgent.
Status :: struct {
	id, state, kind, app, title, message: string,   // (owned) state: idle working done blocked error
	progress: int,                                   // -1: none
}

// A client attached to a pane, and the size it gives it.
Attach :: struct {
	client: ^Client_Conn,
	size:   Size,      // {}: none given yet
}

Pane :: struct {
	id:       u32,
	server:   ^Server,
	lock:     sync.Mutex,
	pty:      ^pty.Pty,
	term:     vt.Terminal,
	effects:  vt.Effects,
	offset:   u64,               // bytes the program wrote since the start
	size:     Size,              // the pane's, the smallest of its clients'
	attached: [dynamic]Attach,
	// what the program said (under the pane's lock; read by the broadcaster)
	title, pwd, program, dir: string,   // (owned)
	statuses: [dynamic]Status,
	progress: int,               // OSC 9;4: -1 none, else 0..100 (-2: indeterminate)
	progress_error: bool,
	bell:     bool,              // rang since it was last shown
	last_exit: int,              // the last command's code (OSC 133;D), -1 none
	exited:   bool,
	exit_code: int,
	command:  []string,          // what it runs (nil: the shell)
	spare:    bool,              // started ahead, in no tab yet
	keep:     bool,              // stays after its program ends (run --keep)
	waiters:  [dynamic]Waiter,   // run --wait: the replies owed at its end
	resume:   Resume_Record,     // OSC 7577: how its program comes back
	token:    string,            // OSC7577_TOKEN given to its first process (owned)
	ring:     Ring,              // the last bytes, for a client that comes back from where it stopped
	reader:   rawptr,            // its reader thread
	refs:     int,               // (atomic) its reader's hold and pane_get's: freed at none
}

Waiter :: struct { client: ^Client_Conn, id: i64, capture: bool }

// The last RING_SIZE bytes of a pane's output, by offset: a client that lost its link asks from where it stopped.
RING_SIZE :: 1 << 20
Ring :: struct {
	data:  []u8,
	end:   u64,   // the offset after the last byte kept
}

ring_put :: proc(r: ^Ring, data: []u8, end: u64) {
	if r.data == nil { r.data = make([]u8, RING_SIZE) }
	src := data
	if len(src) > RING_SIZE { src = src[len(src) - RING_SIZE:] }
	start := end - u64(len(src))
	for b, i in src { r.data[(start + u64(i)) % RING_SIZE] = b }
	r.end = end
}

// The bytes from `from` to the end, if the ring still has them.
ring_from :: proc(r: ^Ring, from: u64, allocator := context.temp_allocator) -> (out: []u8, ok: bool) {
	if from > r.end || r.end - from > RING_SIZE || r.data == nil { return }
	out = make([]u8, int(r.end - from), allocator)
	for i in 0 ..< len(out) { out[i] = r.data[(from + u64(i)) % RING_SIZE] }
	return out, true
}

////////////////////////////////
// The layout

node_leaf :: proc(pane: u32) -> ^Node {
	n := new(Node)
	n.pane = pane
	return n
}

node_free :: proc(n: ^Node) {
	if n == nil { return }
	node_free(n.a)
	node_free(n.b)
	free(n)
}

// The leaf of `pane` and its parent (nil: the root).
node_find :: proc(n: ^Node, pane: u32, parent: ^Node = nil) -> (leaf, up: ^Node) {
	if n == nil { return }
	if n.pane == pane && n.a == nil { return n, parent }
	if l, p := node_find(n.a, pane, n); l != nil { return l, p }
	return node_find(n.b, pane, n)
}

// The panes of a layout, left to right and top to bottom.
node_panes :: proc(n: ^Node, out: ^[dynamic]u32) {
	if n == nil { return }
	if n.a == nil { append(out, n.pane); return }
	node_panes(n.a, out)
	node_panes(n.b, out)
}

// `pane` split: a new leaf of `new_pane` beside it.
node_split :: proc(root: ^Node, pane, new_pane: u32, axis: Axis, ratio: f32) -> bool {
	leaf, _ := node_find(root, pane)
	if leaf == nil { return false }
	leaf.a, leaf.b = node_leaf(pane), node_leaf(new_pane)
	leaf.pane, leaf.axis, leaf.ratio = 0, axis, clamp(ratio, 0.1, 0.9)
	return true
}

// `pane` out of the layout: its sibling takes its parent's place. The new root (nil: the layout is empty).
node_remove :: proc(root: ^Node, pane: u32) -> ^Node {
	leaf, up := node_find(root, pane)
	if leaf == nil { return root }
	if up == nil { free(leaf); return nil }
	other := up.a == leaf ? up.b : up.a
	free(leaf)
	up^ = other^
	free(other)
	return root
}

tab_free :: proc(t: ^Tab) {
	node_free(t.root)
	delete(t.title)
	free(t)
}

session_free :: proc(s: ^Session) {
	for t in s.tabs { tab_free(t) }
	delete(s.tabs)
	delete(s.name)
	delete(s.dir)
	delete(s.group)
	free(s)
}

// (an owned string replaced)
set_text :: proc(field: ^string, value: string) {
	if field^ == value { return }
	delete(field^)
	field^ = strings.clone(value)
}
