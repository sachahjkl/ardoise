// termview (in ardoise until it replaces the toolkit's gt:term): a terminal's grid as a widget: the cells of a screen
// drawn from rows kept between frames, a selection made with the pointer, keys and the mouse turned into bytes, the
// scrollback under the toolkit's scroll bar, a fine scroll in pixels, a zoom, a cursor that blinks, hyperlinks.
//
// The widget emulates nothing. A Source gives it the screen (rows of cells, which rows changed, the cursor, the
// scrollback) and takes what it sends back (bytes, a new size, a scroll, a selection). vt_screen.odin is the standard
// source, over gt:vt (libghostty-vt). What changed from gt:term: src/md/features/termview.md.
package termview

import "base:runtime"
import "core:hash"
import "gt:draw"
import tk_font "gt:font"
import "gt:platform"
import "gt:ui"

Color :: draw.Color

Cell_Flag :: enum u8 {
	Bold,
	Italic,
	Faint,       // its text drawn at Style.faint of its colour
	Inverse,     // its text and its background change places
	Invisible,   // its text is not drawn
	Strike,
	Overline,
	Selected,    // in the selection: drawn in Style.selection
}
Cell_Flags :: bit_set[Cell_Flag; u8]

// SGR 4 and 4:1 to 4:5.
Underline :: enum u8 { None, Single, Double, Curly, Dotted, Dashed }

// One cell of a row, as the source reads it. Its text is only read during the call (sink_cell).
Cell :: struct {
	text:   string,   // its grapheme, UTF-8 ("": nothing in it; the second half of a wide cell is empty)
	fg:     Color,
	bg:     Color,
	has_bg: bool,     // false: the grid's background (Picture.background)
	flags:  Cell_Flags,
	underline: Underline,
	underline_color: Color,
	has_underline_color: bool,   // false: the text's colour
	wide:   bool,     // its grapheme takes this cell and the next
	link:   u32,      // its hyperlink (OSC 8), an id the source keeps (0: none)
}

// Which rows of the picture changed since the source's rows were last read.
Dirty :: enum u8 {
	None,   // none: the rows are not read
	Rows,   // some: each row says (sink_row)
	All,    // every row is read again
}

Cursor_Shape :: enum u8 { Block, Bar, Underline, Hollow }

Cursor :: struct {
	shown: bool,      // visible, and in the rows shown
	x, y:  int,       // its cell, in the rows shown
	shape: Cursor_Shape,
	color: Color,
	blinking: bool,   // the program asked for a blinking cursor
	wide:  bool,      // on a wide cell: two cells wide
}

// What the source says of its screen when the widget draws it (Source.picture).
Picture :: struct {
	dirty:      Dirty,
	foreground: Color,   // the text of a cell without its own background: an inverse cell takes it as background
	background: Color,
	cursor:     Cursor,
	above:      int,     // rows the source gives above the rows shown (its overscan): the fine scroll draws them
	held:       bool,    // the program holds its output (mode 2026): the last picture stays
}

// The scrollback in rows: all of them, the first one shown, how many are shown.
Scrollbar :: struct { total, offset, len: int }

// What the program behind the screen asked of its terminal, as far as the widget is concerned.
Mode :: enum u8 {
	Bracketed_Paste,   // a paste comes between ESC [200~ and ESC [201~
	App_Cursor,        // the arrows say ESC O and not ESC [ (DECCKM): read by the toolkit's own encoder (xterm_key)
	Mouse_Tracking,    // the program wants the mouse (Source.encode_mouse says it): the pointer selects only with Shift
	Focus_Events,      // the program wants to know when the grid gets and loses the keyboard (mode 1004)
}
Modes :: bit_set[Mode; u8]

// What the widget asks of the source's selection. The source keeps it: its ends follow their text as rows come and as
// the grid is wrapped again, which only the emulator can know.
Select_Op :: enum u8 {
	Begin,    // a drag starts on `cell` (of the rows shown): the selection there is dropped, that cell is followed
	Extend,   // the selection runs from where the drag began to `cell`
	End,      // the drag is over: what was followed for it is let go, the selection stays
	All,      // all of the screen and its scrollback
	Drop,     // no selection
	Has,      // whether there is one (the answer)
	Word,     // the word under `cell` (a double click)
	Line,     // the line under `cell` (a triple click)
}

Key_Input :: struct {
	key:     platform.Key,
	mods:    platform.Modifiers,
	repeat:  bool,
	release: bool,     // a key let go (the kitty keyboard protocol reports them)
	text:    string,   // what the key types with the keyboard's layout ("": nothing, or not known yet)
}

Mouse_Action :: enum u8 { Press, Release, Motion }
Mouse_Button :: enum u8 { None, Left, Right, Middle, Wheel_Up, Wheel_Down }

// A mouse event for a program that tracks the mouse, with what an encoder needs of the grid.
Mouse_Input :: struct {
	action: Mouse_Action,
	button: Mouse_Button,
	mods:   platform.Modifiers,
	held:   bool,      // a button is down: a motion is a drag
	pos:    [2]f32,    // in the grid's box, from its top left, inside it
	size:   [2]f32,    // the box
	cell:   [2]f32,    // a cell
	pad_lo: [2]f32,    // between the box and the cells: at its left and its top (the grid is centered: grid_origin)
	pad_hi: [2]f32,    // ... at its right and its bottom
}

// The screen behind the widget. `data` goes to each procedure. The ones marked optional may be nil.
Source :: struct {
	data: rawptr,
	// The screen as it is now, for the frame being drawn. ok = false: nothing is drawn.
	picture: proc(data: rawptr) -> (p: Picture, ok: bool),
	// The rows of that picture, top to bottom (the overscan's first): each by sink_row, then, if it says so, its cells by
	// sink_cell. The source then takes its dirty flags as read. Not called when the picture says Dirty.None.
	rows: proc(data: rawptr, sink: ^Sink),
	scrollbar: proc(data: rawptr) -> (bar: Scrollbar, ok: bool),
	// Moves the rows shown by `delta` (up: below 0); `bottom`: to the last rows.
	scroll: proc(data: rawptr, delta: int, bottom: bool),
	// The grid laid out (each build): its size in cells. `changed`: another than the last one.
	resize: proc(data: rawptr, cols, rows: int, cell: [2]int, changed: bool),
	// Bytes for the program behind the screen (typed, pasted, the mouse). Optional: nil reads only.
	write: proc(data: rawptr, bytes: string),
	modes: proc(data: rawptr) -> Modes,
	// Optional: a key's bytes in `buf` (nil: xterm_key's). Returns how many.
	encode_key: proc(data: rawptr, k: Key_Input, buf: []u8) -> int,
	// Optional: a mouse event's bytes in `buf`. Returns how many. nil: the mouse is never reported.
	encode_mouse: proc(data: rawptr, m: Mouse_Input, buf: []u8) -> int,
	// Optional: a focus change's bytes (mode 1004). Returns how many.
	encode_focus: proc(data: rawptr, focused: bool, buf: []u8) -> int,
	// Optional: nil, nothing is selected.
	select: proc(data: rawptr, op: Select_Op, cell: [2]int) -> bool,
	selection_text: proc(data: rawptr, allocator: runtime.Allocator) -> string,
	// Optional: the address of the hyperlink on `cell` (of the rows shown), "" none.
	link_at: proc(data: rawptr, cell: [2]int, allocator: runtime.Allocator) -> string,
	// Optional: the images of the picture last taken: their placements into `places` (cleared first), and the pixels of
	// each image the view has not (has_image) into `pixels`, allocated with the view's allocator.
	images: proc(data: rawptr, v: ^View, places: ^[dynamic]Image_Place, pixels: ^[dynamic]Image_Pixels),
}

// How the grid looks, given at each build.
Style :: struct {
	fonts:        ^tk_font.State,
	font:         tk_font.Font_Id,
	font_bold:    tk_font.Font_Id,
	font_italic:  tk_font.Font_Id,   // (0: the regular face)
	font_bold_italic: tk_font.Font_Id,
	font_size:    f32,   // at zoom 1
	pad:          f32,   // between the box and the cells, at least (what the cells leave goes half on each side)
	background:   Color,
	selection:    Color,
	link:         Color, // the underline of the hyperlink under the pointer
	faint:        f32,   // the alpha of a faint cell's text, times its colour's
	cursor_alpha: f32,   // the alpha of a block cursor
	blink:        bool,  // the cursor blinks when the program asks for it
	line_height:  f32,   // times the face's own (0: 1)
	dim:          f32,   // the grid darkened by this much (a pane without the keyboard: 0 none)
}

// A grid's cells as last laid out: its face's size (the style's times the zoom) and what follows from it.
Metrics :: struct {
	font_size, cell_w, cell_h, ascent: f32,
	spacing, spacing_bold: f32,   // what a letter of the face (its bold) is short of a cell: each letter is drawn on its cell
	underline_at, thickness: f32, // below the baseline; a line's width
}

// What the pointer holds on the grid. Its release comes wherever the pointer is: press_end.
Press :: enum u8 { None, Select, Program }

// A row as it is drawn, in columns and not in pixels: a new face size or zoom moves it without building it again.
Row :: struct {
	text:  [dynamic]u8,     // the text of all its runs, one after the other
	runs:  [dynamic]Run,
	fills: [dynamic]Fill,
	marks: [dynamic]Mark,
	links: [dynamic]Link_Span,   // not drawn: what the pointer finds (the hovered link is drawn over the rows)
	sum:   u64,             // of its text, runs, fills and marks: two rows of one sum draw the same (row_picture)
}

// Cells side by side of the same look go together: a row is a few runs of text, not one draw per cell.
Run  :: struct { col: u16, from, to: u32, color: Color, bold, italic, wide: bool }   // (its text: the row's text[from:to])
Fill :: struct { from, to: u16, color: Color, selected: bool }        // columns from..<to
Mark_Kind :: enum u8 { Single, Double, Curly, Dotted, Dashed, Strike, Overline }
Mark :: struct { from, to: u16, color: Color, kind: Mark_Kind }
Link_Span :: struct { from, to: u16, id: u32 }

ZOOM_MIN     :: 0.5
ZOOM_MAX     :: 3
// A zoom at rest after this long without a step: the grid then takes its new size. Each new number of columns wraps
// every row of the scrollback again, thousands of them: not at every notch of the wheel.
ZOOM_REST_MS :: 150.0
KEY_BYTES    :: 128   // the most a key or a mouse event is encoded in
BLINK_MS     :: 530.0 // half a cursor's blink

View :: struct {
	source:    Source,
	read_only: bool,     // nothing is typed: the keys that are not for reading are the program's, the pointer selects
	// Its zoom is a zoom zone's (ui.zoom_zone): the standard zoom keys and Ctrl+wheel reach it through the interface.
	zone:      ui.Zoom_Zone,
	zoom:      f32,      // times Style.font_size: the zone's, as the last build read it
	zoom_ms:   f64,      // when it last changed (0: never)
	hold:      bool,     // the program awaits a whole new picture (a size just given): the last one drawn stays until then
	cols, rows: int,     // the grid, as the source was last told
	fitted:    bool,     // laid out once: until then its size says nothing
	fixed:     [2]int,   // a size the grid keeps whatever its box (another client's, smaller): 0 none
	// As last built
	box:       ui.Key,
	rect:      draw.Rect,
	origin:    [2]f32,   // the top left of the cells: the grid centered in the box (grid_origin)
	metrics:   Metrics,
	style:     Style,
	focused:   bool,     // its box has the keyboard: a solid cursor
	bar_at:    f32,      // where scroll_sync put the box's scroll: another place is the scroll bar, moved
	bar_set:   bool,     // scroll_sync put this box's scroll once: until then, bar_at is an older box's
	fine:      f32,      // the fine scroll: pixels the rows are moved down, within a row (0 ..< cell_h)
	// The picture: rebuilt only for rows the source says changed (refresh)
	picture:   Picture,
	drawn:     bool,     // a picture was taken once
	lines:     [dynamic]Row,
	stale:     bool,     // the look of every row moved (recolour): all are built again
	rows_built: int,     // rows built since init: what a test counts
	refreshes: int,      // pictures taken since init: what a test counts
	// The rows as drawn: a picture per row's sum and look, kept while a row shows it (widget.odin, src/md/features/termview.md)
	pictures:  map[u64]Row_Picture,
	spare:     [dynamic]^draw.Picture,   // released pictures, recorded over by the next new rows
	draws:     u64,      // draws since init: a picture no row asked for in the last one goes
	rows_recorded: int,  // rows recorded since init: what a test counts
	direct:    bool,     // the rows drawn without pictures (a first frame drawn by the processor, a test)
	// The cursor's blink: shown since blink_ms
	blink_ms:  f64,
	blink_at:  [2]int,
	// The pointer
	press:        Press,
	press_button: platform.Mouse_Button,
	press_pos:    [2]f32,
	press_cell:   [2]int,   // where a selection's drag began: it selects once the pointer leaves that cell
	hover_link:   u32,      // the hyperlink under the pointer (0: none)
	hover_ctrl:   bool,     // with Ctrl held: a click opens it
	clicks:       int,      // presses in a row on one cell (2: a word, 3: a line)
	click_ms:     f64,
	focus_told:   int,      // the focus last told to the program (mode 1004): 0 never, 1 out, 2 in
	// The images (images.odin)
	places:       [dynamic]Image_Place,
	pixels:       [dynamic]Image_Pixels,
	textures:     map[u64]Image_Tex,
	link_uri:     string,   // the hyperlink a click asked to open (Outcome.Open_Link; the frame's temp memory)
	last_key:     platform.Key,         // the last key pressed: its Text comes after it
	last_mods:    platform.Modifiers,
}

// `cols` and `rows`: the size the source starts with, until the grid is laid out.
init :: proc(v: ^View, source: Source, cols, rows: int, allocator := context.allocator) {
	v^ = {source = source, zoom = 1, cols = cols, rows = rows, zone = {min = ZOOM_MIN, max = ZOOM_MAX}}
	v.lines = make([dynamic]Row, allocator)   // (its rows take its allocator: they are built in a frame, never in its temp one)
	v.pictures = make(map[u64]Row_Picture, allocator)
	v.spare = make([dynamic]^draw.Picture, allocator)
}

destroy :: proc(v: ^View) {
	ui.zoom_zone_destroy(&v.zone)
	images_destroy(v)
	for _, kept in v.pictures { picture_free(v, kept.pic) }
	for pic in v.spare { picture_free(v, pic) }
	delete(v.pictures)
	delete(v.spare)
	for &r in v.lines { row_delete(&r) }
	delete(v.lines)
	v.lines = nil
}

// The colours the source gives moved (a new theme): every row is built again at the next draw.
recolour :: proc(v: ^View) { v.stale = true }

// Takes the source's picture and builds again the rows it says changed: none when nothing changed, and then the source
// reads none of its cells. (The draw does it; a test, out of a frame.) False: no picture.
refresh :: proc(v: ^View) -> bool {
	if v.hold && v.drawn { return true }
	if v.source.picture == nil { return false }
	p, ok := v.source.picture(v.source.data)
	if !ok { return false }
	v.refreshes += 1
	if p.held && v.drawn { return true }   // (a synchronized update: the last picture until the program ends it)
	v.picture, v.drawn = p, true
	every := v.stale || p.dirty == .All
	if every || p.dirty != .None {
		sink := Sink{view = v, every = every}
		v.source.rows(v.source.data, &sink)
		sink_end(&sink)
	}
	if v.source.images != nil {
		if v.places == nil {
			v.places = make([dynamic]Image_Place, v.lines.allocator)
			v.pixels = make([dynamic]Image_Pixels, v.lines.allocator)
		}
		v.source.images(v.source.data, v, &v.places, &v.pixels)
	}
	v.stale = false
	return true
}

////////////////////////////////
// The rows, as the source gives them

// Where Source.rows puts what it reads.
Sink :: struct {
	view:  ^View,
	every: bool,
	y:     int,      // the next row
	row:   ^Row,     // the row being built (nil: kept)
	x:     u16,      // its next cell
	run_from: int,
	run_col:  u16,
	run_color: Color,
	run_bold, run_italic: bool,
}

// The next row. `changed`: its own dirty flag. True: it is built again, and its cells follow (sink_cell); false: it is
// kept as it was, and the source gives none of them.
sink_row :: proc(s: ^Sink, changed: bool) -> bool {
	sink_close(s)
	v := s.view
	y := s.y
	s.y += 1
	fresh := y == len(v.lines)   // (never built: whatever its flag says)
	if fresh {
		a := v.lines.allocator
		append(&v.lines, Row{text = make([dynamic]u8, a), runs = make([dynamic]Run, a), fills = make([dynamic]Fill, a), marks = make([dynamic]Mark, a), links = make([dynamic]Link_Span, a)})
	}
	if !s.every && !fresh && !changed { return false }
	r := &v.lines[y]
	clear(&r.text); clear(&r.runs); clear(&r.fills); clear(&r.marks); clear(&r.links)
	v.rows_built += 1
	s.row, s.x, s.run_from, s.run_col, s.run_color, s.run_bold, s.run_italic = r, 0, 0, 0, {}, false, false
	return true
}

// The next cell of the row. What is not ASCII stands alone, at the column it belongs to, whatever width the fallback
// face gives it.
sink_cell :: proc(s: ^Sink, c: Cell) {
	r := s.row
	if r == nil { return }
	x := s.x
	s.x += 1
	p := &s.view.picture
	fg, bg, has_bg := c.fg, c.bg, c.has_bg
	if .Inverse in c.flags { fg, bg, has_bg = has_bg ? bg : p.background, fg, true }
	if .Selected in c.flags {
		row_fill(r, x, {}, true)
	} else if has_bg {
		row_fill(r, x, bg, false)
	}
	color := fg
	if .Faint in c.flags { color.a *= s.view.style.faint if s.view.style.faint > 0 else 1 }
	if c.underline != .None {
		kinds := [Underline]Mark_Kind{.None = .Single, .Single = .Single, .Double = .Double, .Curly = .Curly, .Dotted = .Dotted, .Dashed = .Dashed}
		row_mark(r, x, c.has_underline_color ? c.underline_color : color, kinds[c.underline])
	}
	if .Strike in c.flags { row_mark(r, x, color, .Strike) }
	if .Overline in c.flags { row_mark(r, x, color, .Overline) }
	if c.link != 0 { row_link(r, x, c.link) }
	text := .Invisible in c.flags ? "" : c.text
	bold, italic := .Bold in c.flags, .Italic in c.flags
	started := len(r.text) > s.run_from
	if text == "" {
		if started { append(&r.text, ' ') }
		return
	}
	ascii := len(text) == 1 && text[0] < 0x80
	if !ascii || color != s.run_color || bold != s.run_bold || italic != s.run_italic || !started {
		run_close(r, s.run_from, s.run_col, s.run_color, s.run_bold, s.run_italic)
		s.run_from, s.run_col, s.run_color, s.run_bold, s.run_italic = len(r.text), x, color, bold, italic
	}
	append(&r.text, text)
	if !ascii {
		run_close(r, s.run_from, s.run_col, s.run_color, s.run_bold, s.run_italic, c.wide)
		s.run_from = len(r.text)
	}
}

@(private)
sink_close :: proc(s: ^Sink) {
	if r := s.row; r != nil {
		run_close(r, s.run_from, s.run_col, s.run_color, s.run_bold, s.run_italic)
		r.sum = row_sum(r)
	}
	s.row = nil
}

// Field by field: the padding of a struct is no part of what a row draws.
@(private)
row_sum :: proc(r: ^Row) -> u64 {
	color :: proc(h: u64, c: Color) -> u64 {
		h := h
		for x in c { h = sum_mix(h, u64(transmute(u32)x)) }
		return h
	}
	h := hash.fnv64a(r.text[:])
	for run in r.runs {
		h = sum_mix(h, u64(run.col) | u64(run.bold) << 16 | u64(run.italic) << 17 | u64(run.wide) << 18)
		h = sum_mix(h, u64(run.from) | u64(run.to) << 32)
		h = color(h, run.color)
	}
	h = sum_mix(h, 0x66)   // (a run's end and a fill's start never read alike)
	for f in r.fills {
		h = sum_mix(h, u64(f.from) | u64(f.to) << 16 | u64(f.selected) << 32)
		h = color(h, f.color)
	}
	h = sum_mix(h, 0x6d)
	for k in r.marks {
		h = sum_mix(h, u64(k.from) | u64(k.to) << 16 | u64(k.kind) << 32)
		h = color(h, k.color)
	}
	return h
}

@(private)
sum_mix :: proc(h, x: u64) -> u64 {
	y := (h ~ x) * 0x100000001b3
	return y ~ (y >> 29)
}

// (fewer rows: the view is shorter, and only a full read says so)
@(private)
sink_end :: proc(s: ^Sink) {
	sink_close(s)
	v := s.view
	for len(v.lines) > s.y { r := pop(&v.lines); row_delete(&r) }
}

@(private)
run_close :: proc(r: ^Row, from: int, col: u16, color: Color, bold, italic: bool, wide := false) {
	if from > len(r.text) { return }
	end := len(r.text)
	for end > from && r.text[end - 1] == ' ' { end -= 1 }   // (the spaces after a run's last letter draw nothing)
	resize(&r.text, end)
	if end > from { append(&r.runs, Run{col, u32(from), u32(end), color, bold, italic, wide}) }
}

// (cells side by side of one colour, or of the selection, are one rectangle)
@(private)
row_fill :: proc(r: ^Row, x: u16, color: Color, selected: bool) {
	if n := len(r.fills); n > 0 {
		last := &r.fills[n - 1]
		if last.to == x && last.selected == selected && (selected || last.color == color) { last.to = x + 1; return }
	}
	append(&r.fills, Fill{x, x + 1, color, selected})
}

@(private)
row_mark :: proc(r: ^Row, x: u16, color: Color, kind: Mark_Kind) {
	// (a cell underlined, struck and overlined adds three: the ones before the last may be of its kind)
	for i := len(r.marks) - 1; i >= max(len(r.marks) - 3, 0); i -= 1 {
		m := &r.marks[i]
		if m.kind == kind && m.to == x && m.color == color { m.to = x + 1; return }
	}
	append(&r.marks, Mark{x, x + 1, color, kind})
}

@(private)
row_link :: proc(r: ^Row, x: u16, id: u32) {
	if n := len(r.links); n > 0 {
		last := &r.links[n - 1]
		if last.to == x && last.id == id { last.to = x + 1; return }
	}
	append(&r.links, Link_Span{x, x + 1, id})
}

@(private)
row_delete :: proc(r: ^Row) {
	delete(r.text); delete(r.runs); delete(r.fills); delete(r.marks); delete(r.links)
}

// The row shown at `y` (0: the first row of the grid, whatever the overscan above it).
row_shown :: proc(v: ^View, y: int) -> ^Row {
	i := y + v.picture.above
	if i < 0 || i >= len(v.lines) { return nil }
	return &v.lines[i]
}

// The text of a row's runs as drawn, its gaps as spaces: what a test reads. `y`: a row shown.
row_text :: proc(v: ^View, y: int, allocator := context.temp_allocator) -> string {
	r := row_shown(v, y)
	if r == nil { return "" }
	out := make([dynamic]u8, allocator)
	col := 0
	for run in r.runs {
		for col < int(run.col) { append(&out, ' '); col += 1 }
		s := string(r.text[run.from:run.to])
		append(&out, s)
		for _ in s { col += 1 }
		if run.wide { col += 1 }
	}
	return string(out[:])
}
