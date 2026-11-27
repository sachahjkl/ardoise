package termview

// The standard source: a gt:vt terminal (libghostty-vt) behind a lock. One thread writes into it (screen_feed: the bytes
// of a PTY or of a server's stream), in slices, so that the interface takes the lock between two of them. The interface
// takes the screen at most once per frame: render_state_begin_update under the lock, end_update after it, and reads the
// rows from the render state, which is its own, without the lock. It reads only the rows that changed.
//
// What the program asks of its terminal (vt.Effects) runs on the writing thread, during screen_feed, under the lock: the
// owner's procedures do little and post the rest.

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:time"
import "gt:draw"
import "gt:platform"
import vt "../vt"

// The longest a program holds its output (mode 2026) before the screen is drawn anyway: a program that died holding it
// must not freeze its pane.
HOLD_MOST_MS :: 1000.0
// The most bytes parsed under one hold of the lock: the interface waits at most that long for it.
FEED_SLICE :: 64 * 1024

Screen :: struct {
	lock:      sync.Mutex,     // the terminal's: the writing thread and the interface
	term:      vt.Terminal,
	effects:   vt.Effects,     // installed on the terminal: the owner's (screen_effects) around the screen's own hold
	owner:     Owner_Effects,
	// the interface's alone
	state:     vt.Render_State,
	rows_it:   vt.Render_State_Row_Iterator,
	images_it: vt.Render_State_Image_Iterator,
	cells:     vt.Render_State_Row_Cells,
	colors:    vt.Render_State_Colors,
	key_enc:   vt.Key_Encoder,
	key_ev:    vt.Key_Event,
	mouse_enc: vt.Mouse_Encoder,
	mouse_ev:  vt.Mouse_Event,
	formatter: vt.Formatter,
	anchor:    vt.Tracked_Grid_Ref,   // the cell a drag began on (nil: none)
	utf:       [dynamic]u8,           // a cell's grapheme, read
	// what the owner is told
	user:      rawptr,
	on_write:  proc(user: rawptr, bytes: string),                       // typed, pasted, the mouse: for the program
	on_resize: proc(user: rawptr, cols, rows: int, cell: [2]int),       // the grid laid out at another size
	// shared with the writing thread
	fed:       u64,     // (atomic) bytes written in since the start
	changed:   bool,    // (atomic) written since the last picture: the interface has something to draw
	held:      bool,    // (atomic) the program holds its output (mode 2026)
	held_tick: time.Tick,
	cols, rows: int,
	cell:      [2]int,
}

// A terminal of `cols` × `rows` and `scrollback` lines (0: the library's default). `above`: overscan rows the fine
// scroll draws (1).
screen_init :: proc(s: ^Screen, cols, rows: int, scrollback := 10_000) -> bool {
	s.cols, s.rows = cols, rows
	if vt.terminal_new(nil, &s.term, u16(cols), u16(rows)) != vt.SUCCESS { return false }
	if scrollback > 0 {
		lines := uint(scrollback)
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines)
	}
	vt.render_state_new(nil, &s.state)
	vt.render_state_row_iterator_new(nil, &s.rows_it)
	vt.render_state_image_iterator_new(nil, &s.images_it)
	vt.png_decoder_install()
	vt.render_state_row_cells_new(nil, &s.cells)
	vt.key_encoder_new(nil, &s.key_enc)
	vt.key_event_new(nil, &s.key_ev)
	vt.mouse_encoder_new(nil, &s.mouse_enc)
	vt.mouse_event_new(nil, &s.mouse_ev)
	vt.formatter_terminal_new(nil, &s.formatter, s.term)
	unwrap := true   // (a line the grid wrapped is copied as the program wrote it)
	vt.formatter_set(s.formatter, vt.FORMATTER_OPT_UNWRAP, &unwrap)
	over := vt.Render_State_Overscan{above = 1}
	vt.render_state_set(s.state, vt.RENDER_STATE_OPT_OVERSCAN, &over)
	track := true
	vt.mouse_encoder_set(s.mouse_enc, vt.MOUSE_ENCODER_OPT_TRACK_LAST_CELL, &track)
	s.utf = make([dynamic]u8, 0, 64)
	// (the render hold is the screen's own; the owner's effects come with screen_effects)
	s.owner = {screen = s}
	s.effects = owner_wrap(&s.owner)
	vt.effects_install(s.term, &s.effects)
	return true
}

// The owner's effects: the library calls them through the screen, which keeps the render hold for itself and passes it
// on. Under the lock, between two feeds.
screen_effects :: proc(s: ^Screen, e: vt.Effects) {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	s.owner.inner = e
	s.effects = owner_wrap(&s.owner)
	vt.effects_install(s.term, &s.effects)
}

screen_destroy :: proc(s: ^Screen) {
	if s.term == nil { return }
	vt.tracked_grid_ref_free(s.anchor)
	vt.formatter_free(s.formatter)
	vt.mouse_event_free(s.mouse_ev)
	vt.mouse_encoder_free(s.mouse_enc)
	vt.key_event_free(s.key_ev)
	vt.key_encoder_free(s.key_enc)
	vt.render_state_row_cells_free(s.cells)
	vt.render_state_row_iterator_free(s.rows_it)
	vt.render_state_image_iterator_free(s.images_it)
	vt.render_state_free(s.state)
	vt.terminal_free(s.term)
	delete(s.utf)
	s.term = nil
}

// What the program wrote, into the terminal: on the writing thread, in slices, the lock taken for each.
screen_feed :: proc(s: ^Screen, data: []u8) {
	rest := data
	for len(rest) > 0 {
		n := min(len(rest), FEED_SLICE)
		sync.lock(&s.lock)
		vt.terminal_vt_write(s.term, raw_data(rest), uint(n))
		sync.unlock(&s.lock)
		rest = rest[n:]
	}
	sync.atomic_add(&s.fed, u64(len(data)))
	sync.atomic_store(&s.changed, true)
}

// The screen replaced by a snapshot (the writing thread, in the order of its stream): ´native´, libghostty-vt's own
// snapshot, decoded into a new terminal that takes the old one's place; else the screen as VT text, written into a
// terminal reset to ´cols´ × ´rows´. The scrollback limit, the colours and the effects are this screen's again.
// False: the snapshot does not decode (the screen is kept).
screen_load :: proc(s: ^Screen, data: []u8, native: bool, cols, rows: int) -> bool {
	if !native {
		sync.lock(&s.lock)
		vt.terminal_reset(s.term)
		vt.terminal_resize(s.term, u16(cols), u16(rows), u32(s.cell.x), u32(s.cell.y))
		vt.terminal_vt_write(s.term, raw_data(data), uint(len(data)))
		sync.unlock(&s.lock)
		s.cols, s.rows = cols, rows
		sync.atomic_store(&s.changed, true)
		return true
	}
	dec: vt.Snapshot_Decoder
	if vt.snapshot_decoder_new_buf(nil, &dec, raw_data(data), uint(len(data))) != vt.SUCCESS { return false }
	defer vt.snapshot_decoder_free(dec)
	fresh: vt.Terminal
	if vt.snapshot_decoder_decode(dec, &fresh) != vt.SUCCESS || fresh == nil { return false }
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	// (the old terminal's options kept: its scrollback, its colours set by the theme)
	lines: uint
	if vt.terminal_get(s.term, vt.TERMINAL_DATA_SCROLLBACK_MAX_LINES, &lines) == vt.SUCCESS { vt.terminal_set(fresh, vt.TERMINAL_OPT_SCROLLBACK_MAX_LINES, &lines) }
	for pair in ([?][2]vt.Terminal_Data{{vt.TERMINAL_DATA_COLOR_BACKGROUND_DEFAULT, vt.TERMINAL_OPT_COLOR_BACKGROUND}, {vt.TERMINAL_DATA_COLOR_FOREGROUND_DEFAULT, vt.TERMINAL_OPT_COLOR_FOREGROUND}, {vt.TERMINAL_DATA_COLOR_CURSOR_DEFAULT, vt.TERMINAL_OPT_COLOR_CURSOR}}) {
		c: vt.Color_Rgb
		if vt.terminal_get(s.term, pair[0], &c) == vt.SUCCESS { vt.terminal_set(fresh, vt.Terminal_Option(pair[1]), &c) }
	}
	pal: [256]vt.Color_Rgb
	if vt.terminal_get(s.term, vt.TERMINAL_DATA_COLOR_PALETTE_DEFAULT, &pal) == vt.SUCCESS { vt.terminal_set(fresh, vt.TERMINAL_OPT_COLOR_PALETTE, &pal) }
	vt.tracked_grid_ref_free(s.anchor)
	s.anchor = nil
	vt.formatter_free(s.formatter)
	vt.terminal_free(s.term)
	s.term = fresh
	vt.formatter_terminal_new(nil, &s.formatter, s.term)
	unwrap := true
	vt.formatter_set(s.formatter, vt.FORMATTER_OPT_UNWRAP, &unwrap)
	vt.effects_install(s.term, &s.effects)
	s.cols, s.rows = cols, rows
	sync.atomic_store(&s.changed, true)
	return true
}

// The terminal at another size (the writing thread, in the order of its stream; a test).
screen_resize :: proc(s: ^Screen, cols, rows: int, cell: [2]int) {
	sync.lock(&s.lock)
	vt.terminal_resize(s.term, u16(cols), u16(rows), u32(cell.x), u32(cell.y))
	sync.unlock(&s.lock)
	s.cols, s.rows, s.cell = cols, rows, cell
	sync.atomic_store(&s.changed, true)
}

// The palette and the default colours the program's cells take (0xRRGGBB), the theme's.
screen_colors :: proc(s: ^Screen, background, foreground, cursor: u32, palette: ^[256]u32) {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	bg, fg, cur := vt.rgb_of(background), vt.rgb_of(foreground), vt.rgb_of(cursor)
	vt.terminal_set(s.term, vt.TERMINAL_OPT_COLOR_BACKGROUND, &bg)
	vt.terminal_set(s.term, vt.TERMINAL_OPT_COLOR_FOREGROUND, &fg)
	vt.terminal_set(s.term, vt.TERMINAL_OPT_COLOR_CURSOR, &cur)
	if palette != nil {
		p: [256]vt.Color_Rgb
		for x, i in palette { p[i] = vt.rgb_of(x) }
		vt.terminal_set(s.term, vt.TERMINAL_OPT_COLOR_PALETTE, &p)
	}
	sync.atomic_store(&s.changed, true)
}

// The rows shown moved to the previous (´by´ < 0) or next prompt the shell marked (OSC 133).
screen_prompt_jump :: proc(s: ^Screen, by: int) {
	how := vt.Terminal_Scroll_Viewport{tag = vt.TERMINAL_SCROLL_VIEWPORT_DELTA_PROMPT}
	how.value.delta_prompt = by
	sync.lock(&s.lock)
	vt.terminal_scroll_viewport(s.term, how)
	sync.unlock(&s.lock)
	sync.atomic_store(&s.changed, true)
}

// Whether something was written since the last picture (and the picture to take is not held).
screen_changed :: proc(s: ^Screen) -> bool { return sync.atomic_load(&s.changed) }

// The text of the screen and its scrollback, as the program wrote it.
screen_text :: proc(s: ^Screen, allocator := context.allocator) -> string {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	return format_text(s, allocator)
}

screen_source :: proc(s: ^Screen) -> Source {
	return {
		data = s, picture = vt_picture, rows = vt_rows, scrollbar = vt_scrollbar, scroll = vt_scroll, resize = vt_resize,
		write = proc(data: rawptr, bytes: string) {
			s := (^Screen)(data)
			if s.on_write != nil { s.on_write(s.user, bytes) }
		},
		modes = vt_modes, encode_key = vt_encode_key, encode_mouse = vt_encode_mouse, encode_focus = vt_encode_focus,
		select = vt_select, selection_text = vt_selection_text, link_at = vt_link_at, images = vt_images,
	}
}

////////////////////////////////
// The owner's effects, beside the screen's hold

@(private)
Owner_Effects :: struct { screen: ^Screen, inner: vt.Effects }

// (the library has one userdata per terminal: the owner's procedures are called through this, with their own user)
@(private)
owner_wrap :: proc(o: ^Owner_Effects) -> vt.Effects {
	e := o.inner
	e.user = o
	e.xtversion = o.inner.xtversion
	in_ :: proc(user: rawptr) -> ^vt.Effects { return &(^Owner_Effects)(user).inner }
	if o.inner.write_pty != nil { e.write_pty = proc(u: rawptr, d: []u8) { i := in_(u); i.write_pty(i.user, d) } }
	if o.inner.bell != nil { e.bell = proc(u: rawptr) { i := in_(u); i.bell(i.user) } }
	if o.inner.title_changed != nil { e.title_changed = proc(u: rawptr, t: string) { i := in_(u); i.title_changed(i.user, t) } }
	if o.inner.pwd_changed != nil { e.pwd_changed = proc(u: rawptr, t: string) { i := in_(u); i.pwd_changed(i.user, t) } }
	if o.inner.clipboard_write != nil { e.clipboard_write = proc(u: rawptr, l: vt.Clipboard_Location, t: string) -> bool { i := in_(u); return i.clipboard_write(i.user, l, t) } }
	if o.inner.notification != nil { e.notification = proc(u: rawptr, t, b: string) { i := in_(u); i.notification(i.user, t, b) } }
	if o.inner.progress != nil { e.progress = proc(u: rawptr, s: vt.Terminal_Progress_State, p: int) { i := in_(u); i.progress(i.user, s, p) } }
	if o.inner.program_status != nil { e.program_status = proc(u: rawptr, s: ^vt.Terminal_Program_Status) { i := in_(u); i.program_status(i.user, s) } }
	if o.inner.semantic_prompt != nil { e.semantic_prompt = proc(u: rawptr, s: ^vt.Terminal_Semantic_Prompt) { i := in_(u); i.semantic_prompt(i.user, s) } }
	if o.inner.unknown != nil { e.unknown = proc(u: rawptr, s: ^vt.Terminal_Unknown_Sequence) { i := in_(u); i.unknown(i.user, s) } }
	if o.inner.color_scheme != nil { e.color_scheme = proc(u: rawptr) -> (vt.Color_Scheme, bool) { i := in_(u); return i.color_scheme(i.user) } }
	if o.inner.size != nil { e.size = proc(u: rawptr) -> (vt.Size_Report_Size, bool) { i := in_(u); return i.size(i.user) } }
	e.render_hold = proc(u: rawptr, held: bool) {
		o := (^Owner_Effects)(u)
		s := o.screen
		if held { s.held_tick = time.tick_now() }
		sync.atomic_store(&s.held, held)
		if o.inner.render_hold != nil { o.inner.render_hold(o.inner.user, held) }
	}
	return e
}

////////////////////////////////
// The source

@(private)
color_of :: proc(c: vt.Color_Rgb) -> Color { return draw.hex(u32(c.r) << 24 | u32(c.g) << 16 | u32(c.b) << 8 | 0xff) }

@(private)
vt_picture :: proc(data: rawptr) -> (p: Picture, ok: bool) {
	s := (^Screen)(data)
	if s.term == nil { return }
	if sync.atomic_load(&s.held) && time.duration_milliseconds(time.tick_since(s.held_tick)) < HOLD_MOST_MS {
		p.held = true
		return p, true
	}
	sync.atomic_store(&s.changed, false)
	sync.lock(&s.lock)
	r := vt.render_state_begin_update(s.state, s.term)
	sync.unlock(&s.lock)
	vt.render_state_end_update(s.state)
	if r != vt.SUCCESS { return }
	s.colors = vt.sized(vt.Render_State_Colors)
	if vt.render_state_get(s.state, vt.RENDER_STATE_DATA_COLORS, &s.colors) != vt.SUCCESS { return }
	dirty := vt.Render_State_Dirty(vt.RENDER_STATE_DIRTY_FULL)
	vt.render_state_get(s.state, vt.RENDER_STATE_DATA_DIRTY, &dirty)
	p.dirty = dirty == vt.RENDER_STATE_DIRTY_FULL ? .All : dirty == vt.RENDER_STATE_DIRTY_FALSE ? .None : .Rows
	p.foreground, p.background = color_of(s.colors.foreground), color_of(s.colors.background)
	c := vt.sized(vt.Render_State_Cursor)
	vt.render_state_get(s.state, vt.RENDER_STATE_DATA_CURSOR, &c)
	p.cursor = {
		shown = c.visible && c.viewport_has_value, x = int(c.viewport_x), y = int(c.viewport_y),
		blinking = c.blinking, wide = c.wide_tail,
		color = color_of(s.colors.cursor_has_value ? s.colors.cursor : s.colors.foreground),
	}
	switch c.visual_style {
	case vt.CURSOR_STYLE_BAR:          p.cursor.shape = .Bar
	case vt.CURSOR_STYLE_UNDERLINE:    p.cursor.shape = .Underline
	case vt.CURSOR_STYLE_BLOCK_HOLLOW: p.cursor.shape = .Hollow
	case:                              p.cursor.shape = .Block
	}
	over: vt.Render_State_Overscan
	vt.render_state_get(s.state, vt.RENDER_STATE_DATA_OVERSCAN, &over)
	p.above = int(over.above)
	return p, true
}

@(private)
vt_rows :: proc(data: rawptr, sink: ^Sink) {
	s := (^Screen)(data)
	if vt.render_state_get(s.state, vt.RENDER_STATE_DATA_ROW_ITERATOR, &s.rows_it) != vt.SUCCESS { return }
	defer vt.render_state_clean(s.state)
	row_index := 0
	for vt.render_state_row_iterator_next(s.rows_it) {
		defer row_index += 1
		changed := true
		vt.render_state_row_get(s.rows_it, vt.RENDER_STATE_ROW_DATA_DIRTY, &changed)
		if !sink_row(sink, changed) { continue }
		if vt.render_state_row_get(s.rows_it, vt.RENDER_STATE_ROW_DATA_CELLS, &s.cells) != vt.SUCCESS { continue }
		picked := vt.sized(vt.Render_State_Row_Selection)
		has_picked := vt.render_state_row_get(s.rows_it, vt.RENDER_STATE_ROW_DATA_SELECTION, &picked) == vt.SUCCESS
		x: u16 = 0
		link_from: u16 = 0
		in_link := false
		for vt.render_state_row_cells_next(s.cells) {
			defer x += 1
			cell := Cell{fg = color_of(s.colors.foreground)}
			raw: vt.Cell
			vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_RAW, &raw)
			wide := vt.Cell_Wide(vt.CELL_WIDE_NARROW)
			vt.cell_get(raw, vt.CELL_DATA_WIDE, &wide)
			if wide == vt.CELL_WIDE_SPACER_TAIL || wide == vt.CELL_WIDE_SPACER_HEAD {
				// (the second half of a wide grapheme: its background, nothing of its own)
			}
			cell.wide = wide == vt.CELL_WIDE_WIDE
			styled := false
			vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_HAS_STYLING, &styled)
			if styled {
				st: vt.Style
				vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_STYLE, &st)
				f := st.flags
				if f & vt.STYLE_FLAG_BOLD != 0 { cell.flags += {.Bold} }
				if f & vt.STYLE_FLAG_ITALIC != 0 { cell.flags += {.Italic} }
				if f & vt.STYLE_FLAG_FAINT != 0 { cell.flags += {.Faint} }
				if f & vt.STYLE_FLAG_INVERSE != 0 { cell.flags += {.Inverse} }
				if f & vt.STYLE_FLAG_INVISIBLE != 0 { cell.flags += {.Invisible} }
				if f & vt.STYLE_FLAG_STRIKETHROUGH != 0 { cell.flags += {.Strike} }
				if f & vt.STYLE_FLAG_OVERLINE != 0 { cell.flags += {.Overline} }
				u := (f & vt.STYLE_UNDERLINE_MASK) >> vt.STYLE_UNDERLINE_SHIFT
				if u >= 1 && u <= 5 { cell.underline = Underline(u) }
				switch st.underline_color.tag {
				case vt.STYLE_COLOR_RGB:
					cell.underline_color, cell.has_underline_color = color_of(st.underline_color.value.rgb), true
				case vt.STYLE_COLOR_PALETTE:
					cell.underline_color, cell.has_underline_color = color_of(s.colors.palette[st.underline_color.value.palette]), true
				}
				fg: vt.Color_Rgb
				if vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg) == vt.SUCCESS { cell.fg = color_of(fg) }
			}
			bg: vt.Color_Rgb
			if vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg) == vt.SUCCESS { cell.bg, cell.has_bg = color_of(bg), true }
			if has_picked && x >= picked.start_x && x <= picked.end_x { cell.flags += {.Selected} }
			// the hyperlink: cells side by side in one link share an id (the row and its first column)
			linked := false
			vt.cell_get(raw, vt.CELL_DATA_HAS_HYPERLINK, &linked)
			if linked {
				if !in_link { link_from, in_link = x, true }
				cell.link = u32(row_index + 1) << 16 | u32(link_from + 1)
			} else {
				in_link = false
			}
			has_text := false
			vt.cell_get(raw, vt.CELL_DATA_HAS_TEXT, &has_text)
			if has_text {
				buf := vt.Buffer{ptr = raw_data(s.utf), cap = uint(cap(s.utf))}
				r := vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf)
				if r == vt.OUT_OF_SPACE {
					reserve(&s.utf, int(buf.len))
					buf = vt.Buffer{ptr = raw_data(s.utf), cap = uint(cap(s.utf))}
					r = vt.render_state_row_cells_get(s.cells, vt.RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buf)
				}
				if r == vt.SUCCESS { cell.text = string(buf.ptr[:buf.len]) }
			}
			sink_cell(sink, cell)
		}
	}
}

@(private)
vt_scrollbar :: proc(data: rawptr) -> (bar: Scrollbar, ok: bool) {
	s := (^Screen)(data)
	b: vt.Terminal_Scrollbar
	sync.lock(&s.lock)
	r := vt.terminal_get(s.term, vt.TERMINAL_DATA_SCROLLBAR, &b)
	sync.unlock(&s.lock)
	if r != vt.SUCCESS { return }
	return {int(b.total), int(b.offset), int(b.len)}, true
}

@(private)
vt_scroll :: proc(data: rawptr, delta: int, bottom: bool) {
	s := (^Screen)(data)
	how := vt.Terminal_Scroll_Viewport{tag = vt.TERMINAL_SCROLL_VIEWPORT_BOTTOM}
	if !bottom { how = {tag = vt.TERMINAL_SCROLL_VIEWPORT_DELTA}; how.value.delta = delta }
	sync.lock(&s.lock)
	vt.terminal_scroll_viewport(s.term, how)
	sync.unlock(&s.lock)
}

@(private)
vt_resize :: proc(data: rawptr, cols, rows: int, cell: [2]int, changed: bool) {
	s := (^Screen)(data)
	if !changed && cell == s.cell { return }
	if s.on_resize != nil {
		s.on_resize(s.user, cols, rows, cell)
	} else {
		screen_resize(s, cols, rows, cell)
	}
}

@(private)
vt_modes :: proc(data: rawptr) -> Modes {
	s := (^Screen)(data)
	m: Modes
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	if vt.mode_is(s.term, vt.MODE_BRACKETED_PASTE) { m += {.Bracketed_Paste} }
	if vt.mode_is(s.term, vt.MODE_CURSOR_KEYS) { m += {.App_Cursor} }
	if vt.mode_is(s.term, vt.MODE_FOCUS_EVENT) { m += {.Focus_Events} }
	on: bool
	if vt.terminal_get(s.term, vt.TERMINAL_DATA_MOUSE_TRACKING, &on) == vt.SUCCESS && on { m += {.Mouse_Tracking} }
	return m
}

// The encoder's key of one of ours (0: none), and the character it types without Shift.
key_of :: proc(k: platform.Key) -> (key: vt.Key, unshifted: u32) {
	#partial switch k {
	case .A ..= .Z:    return vt.Key(vt.KEY_A + int(k) - int(platform.Key.A)), 'a' + u32(k) - u32(platform.Key.A)
	case .N0 ..= .N9:  return vt.Key(vt.KEY_DIGIT_0 + int(k) - int(platform.Key.N0)), '0' + u32(k) - u32(platform.Key.N0)
	case .F1 ..= .F12: return vt.Key(vt.KEY_F1 + int(k) - int(platform.Key.F1)), 0
	case .Space:     return vt.KEY_SPACE, ' '
	case .Comma:     return vt.KEY_COMMA, ','
	case .Period:    return vt.KEY_PERIOD, '.'
	case .Slash:     return vt.KEY_SLASH, '/'
	case .Minus:     return vt.KEY_MINUS, '-'
	case .Equal:     return vt.KEY_EQUAL, '='
	case .Num_Add:   return vt.KEY_NUMPAD_ADD, '+'
	case .Num_Subtract: return vt.KEY_NUMPAD_SUBTRACT, '-'
	case .Escape:    return vt.KEY_ESCAPE, 0
	case .Return:    return vt.KEY_ENTER, 0
	case .Tab:       return vt.KEY_TAB, 0
	case .Backspace: return vt.KEY_BACKSPACE, 0
	case .Delete:    return vt.KEY_DELETE, 0
	case .Insert:    return vt.KEY_INSERT, 0
	case .Left:      return vt.KEY_ARROW_LEFT, 0
	case .Right:     return vt.KEY_ARROW_RIGHT, 0
	case .Up:        return vt.KEY_ARROW_UP, 0
	case .Down:      return vt.KEY_ARROW_DOWN, 0
	case .Home:      return vt.KEY_HOME, 0
	case .End:       return vt.KEY_END, 0
	case .Page_Up:   return vt.KEY_PAGE_UP, 0
	case .Page_Down: return vt.KEY_PAGE_DOWN, 0
	case .Menu:      return vt.KEY_CONTEXT_MENU, 0
	case .Shift:     return vt.KEY_SHIFT_LEFT, 0
	case .Ctrl:      return vt.KEY_CONTROL_LEFT, 0
	case .Alt:       return vt.KEY_ALT_LEFT, 0
	}
	return 0, 0
}

@(private)
mods_of :: proc(m: platform.Modifiers) -> vt.Mods {
	v: vt.Mods
	if .Shift in m { v |= vt.MODS_SHIFT }
	if .Ctrl in m { v |= vt.MODS_CTRL }
	if .Alt in m { v |= vt.MODS_ALT }
	return v
}

// The kitty keyboard flags the program set (CSI > flags u), 0 none: what its keys are encoded with.
screen_kitty_flags :: proc(s: ^Screen) -> u8 {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	flags: u8
	vt.terminal_get(s.term, vt.TERMINAL_DATA_KITTY_KEYBOARD_FLAGS, &flags)
	return flags
}

// A key as Ghostty says it, with the modes the program set (application cursor keys, the kitty keyboard protocol and
// its flags: releases, every key as an escape code).
@(private)
vt_encode_key :: proc(data: rawptr, k: Key_Input, buf: []u8) -> int {
	s := (^Screen)(data)
	key, unshifted := key_of(k.key)
	if key == 0 && k.text == "" { return 0 }
	sync.lock(&s.lock)
	vt.key_encoder_set_from_terminal(s.key_enc, s.term)
	sync.unlock(&s.lock)
	action := vt.Key_Action(vt.KEY_ACTION_PRESS)
	if k.repeat { action = vt.KEY_ACTION_REPEAT }
	if k.release { action = vt.KEY_ACTION_RELEASE }
	vt.key_event_set_key(s.key_ev, key)
	vt.key_event_set_action(s.key_ev, action)
	vt.key_event_set_mods(s.key_ev, mods_of(k.mods))
	// (Shift made the text: it is consumed by it, as a layout says)
	consumed: vt.Mods = k.text != "" && .Shift in k.mods ? vt.MODS_SHIFT : 0
	vt.key_event_set_consumed_mods(s.key_ev, consumed)
	vt.key_event_set_unshifted_codepoint(s.key_ev, unshifted)
	vt.key_event_set_utf8(s.key_ev, vt.string_of(k.text))
	n: uint
	if vt.key_encoder_encode(s.key_enc, s.key_ev, raw_data(buf), uint(len(buf)), &n) != vt.SUCCESS { return 0 }
	return int(n)
}

@(private)
vt_encode_focus :: proc(data: rawptr, focused: bool, buf: []u8) -> int {
	n: uint
	ev := vt.Focus_Event(focused ? vt.FOCUS_GAINED : vt.FOCUS_LOST)
	if vt.focus_encode(ev, raw_data(buf), uint(len(buf)), &n) != vt.SUCCESS { return 0 }
	return int(n)
}

@(private)
vt_encode_mouse :: proc(data: rawptr, m: Mouse_Input, buf: []u8) -> int {
	s := (^Screen)(data)
	sync.lock(&s.lock)
	vt.mouse_encoder_set_from_terminal(s.mouse_enc, s.term)
	sync.unlock(&s.lock)
	size := vt.sized(vt.Mouse_Encoder_Size)
	size.screen_width, size.screen_height = u32(m.size.x), u32(m.size.y)
	size.cell_width, size.cell_height = u32(m.cell.x), u32(m.cell.y)
	// (the grid is centered in its box: its margins are not alike)
	size.padding_left, size.padding_top, size.padding_right, size.padding_bottom = u32(m.pad_lo.x), u32(m.pad_lo.y), u32(m.pad_hi.x), u32(m.pad_hi.y)
	vt.mouse_encoder_set(s.mouse_enc, vt.MOUSE_ENCODER_OPT_SIZE, &size)
	held := m.held
	vt.mouse_encoder_set(s.mouse_enc, vt.MOUSE_ENCODER_OPT_ANY_BUTTON_PRESSED, &held)
	action: vt.Mouse_Action
	switch m.action {
	case .Press:   action = vt.MOUSE_ACTION_PRESS
	case .Release: action = vt.MOUSE_ACTION_RELEASE
	case .Motion:  action = vt.MOUSE_ACTION_MOTION
	}
	vt.mouse_event_set_action(s.mouse_ev, action)
	button: vt.Mouse_Button
	switch m.button {
	case .None:
	case .Left:       button = vt.MOUSE_BUTTON_LEFT
	case .Right:      button = vt.MOUSE_BUTTON_RIGHT
	case .Middle:     button = vt.MOUSE_BUTTON_MIDDLE
	case .Wheel_Up:   button = vt.MOUSE_BUTTON_FOUR
	case .Wheel_Down: button = vt.MOUSE_BUTTON_FIVE
	}
	if button != 0 { vt.mouse_event_set_button(s.mouse_ev, button) } else { vt.mouse_event_clear_button(s.mouse_ev) }
	vt.mouse_event_set_mods(s.mouse_ev, mods_of(m.mods))
	vt.mouse_event_set_position(s.mouse_ev, {m.pos.x, m.pos.y})
	n: uint
	if vt.mouse_encoder_encode(s.mouse_enc, s.mouse_ev, raw_data(buf), uint(len(buf)), &n) != vt.SUCCESS { return 0 }
	return int(n)
}

@(private)
point_of :: proc(tag: vt.Point_Tag, cell: [2]int) -> vt.Point {
	p := vt.Point{tag = tag}
	p.value.coordinate = {x = u16(max(cell.x, 0)), y = u32(max(cell.y, 0))}
	return p
}

// The selection, the emulation's: the cell a drag began on is followed (a tracked reference), whatever comes before the
// pointer moves.
@(private)
vt_select :: proc(data: rawptr, op: Select_Op, cell: [2]int) -> bool {
	s := (^Screen)(data)
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sel: vt.Selection
	switch op {
	case .Has:
		return vt.terminal_get(s.term, vt.TERMINAL_DATA_SELECTION, &sel) == vt.SUCCESS
	case .Begin:
		vt.tracked_grid_ref_free(s.anchor)
		s.anchor = nil
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SELECTION, nil)
		vt.terminal_grid_ref_track(s.term, point_of(vt.POINT_TAG_VIEWPORT, cell), &s.anchor)
	case .Extend:
		if s.anchor == nil { return false }
		if vt.tracked_grid_ref_snapshot(s.anchor, &sel.start) != vt.SUCCESS { return false }
		if vt.terminal_grid_ref(s.term, point_of(vt.POINT_TAG_VIEWPORT, cell), &sel.end) != vt.SUCCESS { return false }
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SELECTION, &sel)
	case .End:
		vt.tracked_grid_ref_free(s.anchor)
		s.anchor = nil
	case .Drop:
		vt.tracked_grid_ref_free(s.anchor)
		s.anchor = nil
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SELECTION, nil)
	case .All:
		if vt.terminal_select_all(s.term, &sel) != vt.SUCCESS { return false }
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SELECTION, &sel)
	case .Word, .Line:
		ref: vt.Grid_Ref
		if vt.terminal_grid_ref(s.term, point_of(vt.POINT_TAG_VIEWPORT, cell), &ref) != vt.SUCCESS { return false }
		r: vt.Result
		if op == .Word {
			o := vt.sized(vt.Terminal_Select_Word_Options)
			o.ref = ref
			r = vt.terminal_select_word(s.term, &o, &sel)
		} else {
			o := vt.sized(vt.Terminal_Select_Line_Options)
			o.ref = ref
			r = vt.terminal_select_line(s.term, &o, &sel)
		}
		if r != vt.SUCCESS { return false }
		vt.terminal_set(s.term, vt.TERMINAL_OPT_SELECTION, &sel)
	}
	return true
}

// The text selected, wherever it is now (scrolled out of the view too), as the program wrote it.
@(private)
vt_selection_text :: proc(data: rawptr, allocator: runtime.Allocator) -> string {
	s := (^Screen)(data)
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	sel: vt.Selection
	if vt.terminal_get(s.term, vt.TERMINAL_DATA_SELECTION, &sel) != vt.SUCCESS { return "" }
	vt.formatter_set(s.formatter, vt.FORMATTER_OPT_SELECTION, &sel)
	defer vt.formatter_set(s.formatter, vt.FORMATTER_OPT_SELECTION, nil)
	return format_text(s, allocator)
}

// (under the lock)
@(private)
format_text :: proc(s: ^Screen, allocator: runtime.Allocator) -> string {
	out := make([dynamic]u8, allocator)
	if vt.formatter_format(s.formatter, vt.writer_of(&out)) != vt.SUCCESS { delete(out); return "" }
	return string(out[:])
}

@(private)
vt_link_at :: proc(data: rawptr, cell: [2]int, allocator: runtime.Allocator) -> string {
	s := (^Screen)(data)
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	ref: vt.Grid_Ref
	if vt.terminal_grid_ref(s.term, point_of(vt.POINT_TAG_VIEWPORT, cell), &ref) != vt.SUCCESS { return "" }
	need: uint
	vt.grid_ref_hyperlink_uri(&ref, nil, 0, &need)
	if need == 0 { return "" }
	buf := make([]u8, need, allocator)
	got: uint
	if vt.grid_ref_hyperlink_uri(&ref, raw_data(buf), need, &got) != vt.SUCCESS { return "" }
	return strings.clone(string(buf[:got]), allocator)
}

// The placements of the picture last taken (the render state's own, read without the lock), and the pixels of the
// images new to the view (read under the lock: the render state does not copy them), as RGBA.
@(private)
vt_images :: proc(data: rawptr, v: ^View, places: ^[dynamic]Image_Place, pixels: ^[dynamic]Image_Pixels) {
	s := (^Screen)(data)
	clear(places)
	if vt.render_state_get(s.state, vt.RENDER_STATE_DATA_IMAGE_ITERATOR, &s.images_it) != vt.SUCCESS { return }
	// (the terminal's cell, in which the library measures; the view's own, in which it draws)
	sx := s.cell.x > 0 ? v.metrics.cell_w / f32(s.cell.x) : 1
	sy := s.cell.y > 0 ? v.metrics.cell_h / f32(s.cell.y) : 1
	for vt.render_state_image_iterator_next(s.images_it) {
		protocol: vt.Image_Protocol
		id: u32
		generation: u64
		layer: vt.Image_Layer
		z, col, row: i32
		ox, oy, w, h, srcx, srcy, srcw, srch: u32
		get :: proc(it: vt.Render_State_Image_Iterator, key: vt.Render_State_Image_Data, out: rawptr) { vt.render_state_image_get(it, key, out) }
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_PROTOCOL, &protocol)
		if protocol != vt.IMAGE_PROTOCOL_KITTY { continue }
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_IMAGE_ID, &id)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_IMAGE_GENERATION, &generation)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_LAYER, &layer)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_Z, &z)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_VIEWPORT_COL, &col)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW, &row)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X, &ox)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y, &oy)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH, &w)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT, &h)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_SOURCE_X, &srcx)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_SOURCE_Y, &srcy)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH, &srcw)
		get(s.images_it, vt.RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT, &srch)
		key := u64(id) << 32 | (generation & 0xffff_ffff)
		x := f32(col) * v.metrics.cell_w + f32(ox) * sx
		y := f32(row) * v.metrics.cell_h + f32(oy) * sy
		append(places, Image_Place{
			key = key, layer = Image_Layer(clamp(int(layer), 0, 2)), z = z,
			dst = {{x, y}, {x + f32(w) * sx, y + f32(h) * sy}},
			src = {{f32(srcx), f32(srcy)}, {f32(srcx + srcw), f32(srcy + srch)}},
		})
		if has_image(v, key) { continue }
		if p, ok := image_pixels(s, id, key, pixels.allocator); ok { append(pixels, p) }
	}
}

// (an image's pixels, as RGBA, under the terminal's lock)
@(private)
image_pixels :: proc(s: ^Screen, id: u32, key: u64, allocator: runtime.Allocator) -> (p: Image_Pixels, ok: bool) {
	sync.lock(&s.lock)
	defer sync.unlock(&s.lock)
	g: vt.Kitty_Graphics
	if vt.terminal_get(s.term, vt.TERMINAL_DATA_KITTY_GRAPHICS, &g) != vt.SUCCESS || g == nil { return }
	img := vt.kitty_graphics_image(g, id)
	if img == nil { return }
	w, h: u32
	format: vt.Kitty_Image_Format
	data: vt.String
	vt.kitty_graphics_image_get(img, vt.KITTY_GRAPHICS_IMAGE_DATA_WIDTH, &w)
	vt.kitty_graphics_image_get(img, vt.KITTY_GRAPHICS_IMAGE_DATA_HEIGHT, &h)
	vt.kitty_graphics_image_get(img, vt.KITTY_GRAPHICS_IMAGE_DATA_FORMAT, &format)
	if vt.kitty_graphics_image_get(img, vt.KITTY_GRAPHICS_IMAGE_DATA_PIXELS, &data) != vt.SUCCESS || w == 0 || h == 0 { return }
	n := int(w * h)
	src := data.ptr[:data.len]
	rgba := make([]u8, n * 4, allocator)
	switch format {
	case vt.KITTY_IMAGE_FORMAT_RGBA:
		copy(rgba, src)
	case vt.KITTY_IMAGE_FORMAT_RGB:
		for i in 0 ..< min(n, len(src) / 3) { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = src[i * 3], src[i * 3 + 1], src[i * 3 + 2], 255 }
	case vt.KITTY_IMAGE_FORMAT_GRAY:
		for i in 0 ..< min(n, len(src)) { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = src[i], src[i], src[i], 255 }
	case vt.KITTY_IMAGE_FORMAT_GRAY_ALPHA:
		for i in 0 ..< min(n, len(src) / 2) { rgba[i * 4], rgba[i * 4 + 1], rgba[i * 4 + 2], rgba[i * 4 + 3] = src[i * 2], src[i * 2], src[i * 2], src[i * 2 + 1] }
	case:
		delete(rgba, allocator)
		return
	}
	return {key = key, width = int(w), height = int(h), rgba = rgba}, true
}
