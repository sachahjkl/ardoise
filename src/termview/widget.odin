package termview

// The grid in a build: a box that takes the keyboard and scrolls over a space as tall as the scrollback (its scroll bar is
// the toolkit's, held and pressed in its track like every list's), and the rows drawn in it, moved by the fine scroll.

import "core:math"
import "gt:draw"
import "gt:font"
import "gt:ui"

// Builds the grid, all the room it is given. `take_focus`: the program asks that it has the keyboard (a press on it takes
// it anyway). Its id is "###term_box". The box is the zoom zone `v.zone`, showing `zoom_key`.
build :: proc(v: ^View, style: Style, take_focus := false, zoom_key := "") -> (b: ^ui.Box, sig: ui.Signal) {
	v.style = style
	ui.zoom_zone(&v.zone, zoom_key)
	zoom_follow(v)
	s := ui.current_state()
	// (the grid takes its new size once the zoom rests: a frame then, with no input to wake it)
	if s != nil && v.zoom_ms != 0 {
		if left := ZOOM_REST_MS - (ui.now_ms() - v.zoom_ms); left > 0 { ui.wake_within(s, int(math.ceil(left)) + 1) }
	}
	ui.next({width = ui.fill(), height = ui.fill(), cursor = v.hover_link != 0 && v.hover_ctrl ? .Hand : .Text})
	b = ui.build_box({.Clickable, .Focusable, .Clip, .View_Scroll_Y, .View_Clamp_Y}, "###term_box")
	sig = ui.signal(b)
	if sig.pressed || take_focus { ui.set_focus(b.key) }
	// (a box new in this frame has no layout yet: a size read from it would be none, and a program told a grid of two
	// columns redraws for it. The grid keeps its size until its box was laid out once. A box with the same key can be new:
	// a build without the grid (a settings page) freed the old one)
	fresh := b.key != v.box || (s != nil && b.first_build == s.build_index)
	laid := !fresh
	if fresh { v.bar_set = false }
	v.box, v.rect = b.key, b.rect
	focused := ui.focus_key() == b.key
	if focused != v.focused { v.blink_ms = ui.now_ms() }
	v.focused = focused
	focus_tell(v)
	metrics_set(v)
	if laid { fit(v, b.rect) }
	v.origin = grid_origin(v, b.rect)
	scroll_sync(v, b, laid)
	// a selection's drag near or past the top or the bottom scrolls the scrollback, and reaches the rows that come
	if v.press == .Select {
		ui.drag_autoscroll(b.key, .Y)
		select_to(v, cell_at(v, ui.mouse_pos()))
	}
	// (the space the box scrolls over: the view its part, the bar's thumb)
	if ui.parent(b) {
		ui.next({width = ui.fill(), height = ui.px(scroll_height(v, b))})
		ui.build_box({}, "###term_space")
	}
	// the cursor's blink: a frame at each half period, while it blinks
	if s != nil && blinks(v) {
		half := BLINK_MS - math.mod(ui.now_ms() - v.blink_ms, BLINK_MS)
		ui.wake_within(s, int(math.ceil(half)) + 1)
	}
	b.custom, b.custom_user = draw_view, v
	return
}

// (a face's size and the cell it makes: each build, a few measures of one letter)
@(private)
metrics_set :: proc(v: ^View) {
	st := &v.style
	m := &v.metrics
	m.font_size = math.round(st.font_size * v.zoom)
	if st.fonts == nil { return }
	advance := font.text_width(st.fonts, st.font, m.font_size, "M")
	m.cell_w = math.ceil(advance)
	m.spacing = m.cell_w - advance
	m.spacing_bold = m.cell_w - font.text_width(st.fonts, st.font_bold, m.font_size, "M")
	fm := font.metrics(st.fonts, st.font, m.font_size)
	lh := st.line_height > 0 ? st.line_height : 1
	m.cell_h = math.ceil(fm.line_height * lh)
	m.ascent = fm.ascent + math.floor((m.cell_h - fm.line_height) * 0.5)
	m.thickness = max(1, math.round(m.font_size / 14))
	m.underline_at = m.ascent + max(1, math.round(m.font_size / 9))
}

// The grid follows its box immediately: zooming or resizing rewraps on the same frame with zero debounce lag.
@(private)
fit :: proc(v: ^View, r: draw.Rect) {
	m := &v.metrics
	if m.cell_w <= 0 || r.max.x - r.min.x < 1 { return }
	cols, rows := fits(v, r)
	size_set(v, cols, rows, {int(m.cell_w), int(m.cell_h)})
}

// How many cells the box holds.
fits :: proc(v: ^View, r: draw.Rect) -> (cols, rows: int) {
	m := &v.metrics
	pad := v.style.pad
	cols = int(clamp((r.max.x - r.min.x - 2 * pad) / max(m.cell_w, 1), 2, 1000))
	rows = int(clamp((r.max.y - r.min.y - 2 * pad) / max(m.cell_h, 1), 2, 1000))
	return
}

// Where the cells start in `r`: the grid centered in it. Whole pixels: a cell's edges stay on the pixel grid.
grid_origin :: proc(v: ^View, r: draw.Rect) -> [2]f32 {
	m := &v.metrics
	w, h := f32(v.cols) * m.cell_w, f32(v.rows) * m.cell_h
	x := max(math.floor((r.max.x - r.min.x - w) * 0.5), v.style.pad)
	y := max(math.floor((r.max.y - r.min.y - h) * 0.5), v.style.pad)
	if w + 2 * v.style.pad > r.max.x - r.min.x { x = v.style.pad }
	if h + 2 * v.style.pad > r.max.y - r.min.y { y = v.style.pad }
	// (a grid smaller than its box because another client's is smaller: at the top left, the rest the background)
	if v.fixed != {} { x, y = v.style.pad, v.style.pad }
	return r.min + {x, y}
}

// The grid's size in cells, told to the source (the build does it; a test, or a program that lays the grid out itself).
size_set :: proc(v: ^View, cols, rows: int, cell: [2]int) {
	changed := cols != v.cols || rows != v.rows
	v.cols, v.rows, v.fitted = cols, rows, true
	if v.source.resize != nil { v.source.resize(v.source.data, cols, rows, cell, changed) }
	if v.fixed != {} { v.cols, v.rows = min(cols, v.fixed.x), min(rows, v.fixed.y) }
}

// How tall the space the box scrolls over is: the box as many times as the scrollback holds the rows shown.
@(private)
scroll_height :: proc(v: ^View, b: ^ui.Box) -> f32 {
	h := max(b.size.y, 1)
	bar, ok := scrollbar(v)
	if !ok || bar.total <= bar.len || bar.len == 0 { return h }
	return h * f32(bar.total) / f32(bar.len)
}

// The box's scroll and the rows shown, together: the bar moved (held, pressed in its track) moves the rows to where it
// says; else the rows (the wheel, what the program writes, Shift+Page Up) put the box's scroll where they are.
@(private)
scroll_sync :: proc(v: ^View, b: ^ui.Box, laid: bool) {
	bar, ok := scrollbar(v)
	if !ok || bar.total <= bar.len { v.bar_at = 0; v.fine = 0; return }
	limit := ui.view_limit(b)
	if limit <= 0 { return }
	room := f32(bar.total - bar.len)
	// A new box (a pane reparented by a split, or built again after a settings page) starts at view_target.y = 0, and
	// gets its scroll limit a frame or two later: until scroll_sync put its scroll once, that zero is no bar dragged to
	// the top, and must not move the scrollback there.
	if laid && v.bar_set && abs(b.view_target.y - v.bar_at) > 0.5 {
		want := int(math.round(clamp(b.view_target.y / limit, 0, 1) * room))
		scroll(v, want - bar.offset)
		v.fine = 0
		v.bar_at = b.view_target.y
		return
	}
	y := limit * f32(bar.offset) / room
	ui.view_jump(b, y)
	v.bar_at, v.bar_set = y, true
}

// Whether the cursor blinks now: asked for by the program, allowed by the style, with the keyboard.
@(private)
blinks :: proc(v: ^View) -> bool {
	c := v.picture.cursor
	return v.style.blink && c.blinking && c.shown && v.focused
}

@(private)
draw_view :: proc(b: ^ui.Box, user: rawptr, dc: ^draw.Context) {
	v := (^View)(user)
	st := &v.style
	draw.rect(dc, b.rect, st.background)
	if !refresh(v) { return }
	origin := grid_origin(v, b.rect)   // (this frame's rect: the build's may be a layout old)
	v.draws += 1
	m := &v.metrics
	// (the fine scroll moves every row down by v.fine pixels; the rows the source gives above the grid show in that room)
	top := origin.y + v.fine - f32(v.picture.above) * m.cell_h
	// (a row recorded within one pixel and replayed moved by whole pixels: its glyphs land on the sub-pixel positions a
	// direct draw gives them)
	whole := [2]f32{math.floor(origin.x), math.floor(top)}
	frac := [2]f32{origin.x, top} - whole
	look := row_look(v, frac)
	clip := draw.Rect{{b.rect.min.x, origin.y}, {b.rect.max.x, min(b.rect.max.y, origin.y + f32(v.rows) * m.cell_h)}}
	draw.push_clip(dc, clip)
	images_upload(v, dc)
	images_draw(v, dc, {origin.x, origin.y + v.fine}, {.Below_Background, .Below_Text})
	for &r, y in v.lines {
		if len(r.runs) == 0 && len(r.fills) == 0 && len(r.marks) == 0 { continue }
		row_top := whole.y + f32(y) * m.cell_h
		if row_top >= clip.max.y || row_top + m.cell_h <= clip.min.y { continue }
		if v.direct {
			row_paint(v, dc, &r, {origin.x, top + f32(y) * m.cell_h})
			continue
		}
		at := draw.affine_translate({whole.x, row_top})
		pic := row_picture(v, dc, &r, sum_mix(look, r.sum), frac)
		// (an atlas page reused under it: recorded again, once; still stale, it is drawn under a scale, as a dialog grows
		// in: drawn directly rather than recorded at every frame of the animation)
		if draw.replay(dc, pic, at) == .Stale {
			row_record(v, dc, pic, &r, frac)
			if draw.replay(dc, pic, at) == .Stale { row_paint(v, dc, &r, {origin.x, top + f32(y) * m.cell_h}) }
		}
	}
	link_draw(v, dc, origin.x, top)
	images_draw(v, dc, {origin.x, origin.y + v.fine}, {.Above_Text})
	images_forget(v, dc)
	draw.pop_clip(dc)
	// (what no row showed goes: rows scrolled away, rows written over)
	gone := make([dynamic]u64, 0, 16, context.temp_allocator)
	for key, kept in v.pictures { if kept.used != v.draws { append(&gone, key) } }
	for key in gone {
		pic := v.pictures[key].pic
		delete_key(&v.pictures, key)
		if len(v.spare) < len(v.lines) {
			draw.picture_release(pic)
			append(&v.spare, pic)
		} else {
			picture_free(v, pic)
		}
	}
	draw_cursor(v, dc, {origin.x, origin.y + v.fine})
	// (toward the page's own colour: dark on a dark page, pale on a light one)
	if st.dim > 0 { draw.rect(dc, b.rect, {st.background.r, st.background.g, st.background.b, st.dim}) }
}

// The hyperlink under the pointer, underlined in every row it is in: drawn over the rows, never recorded in them (a
// pointer that moves would record them at each step).
@(private)
link_draw :: proc(v: ^View, dc: ^draw.Context, left, top: f32) {
	if v.hover_link == 0 { return }
	m := &v.metrics
	for &r, y in v.lines {
		for l in r.links {
			if l.id != v.hover_link { continue }
			lo := top + f32(y) * m.cell_h + m.underline_at
			draw.rect(dc, {{left + f32(l.from) * m.cell_w, lo}, {left + f32(l.to) * m.cell_w, lo + m.thickness}}, v.style.link)
		}
	}
}

// A row's picture kept between draws.
Row_Picture :: struct {
	pic:  ^draw.Picture,   // (on the heap: a context keeps its address while it holds its ranges)
	used: u64,             // View.draws when a row last showed it
}

// The picture of a row of this content under this look: the one a row of the same cells had (the rows moved up a line,
// the same line again), else recorded now.
@(private)
row_picture :: proc(v: ^View, dc: ^draw.Context, r: ^Row, key: u64, frac: [2]f32) -> ^draw.Picture {
	if kept, ok := &v.pictures[key]; ok {
		kept.used = v.draws
		return kept.pic
	}
	pic := len(v.spare) > 0 ? pop(&v.spare) : new(draw.Picture, v.lines.allocator)
	row_record(v, dc, pic, r, frac)
	v.pictures[key] = {pic, v.draws}
	return pic
}

// What decides how a row's cells look, other than its cells: the faces, their size, the cell, the selection's colour,
// where the grid starts within a pixel.
@(private)
row_look :: proc(v: ^View, frac: [2]f32) -> u64 {
	m, st := &v.metrics, &v.style
	h: u64 = 0xcbf29ce484222325
	for x in ([?]f32{m.font_size, m.cell_w, m.cell_h, m.ascent, m.spacing, m.spacing_bold, m.thickness, m.underline_at, frac.x, frac.y,
			st.selection.r, st.selection.g, st.selection.b, st.selection.a}) {
		h = sum_mix(h, u64(transmute(u32)x))
	}
	h = sum_mix(h, u64(uintptr(st.fonts)))
	h = sum_mix(h, u64(st.font_italic) | u64(st.font_bold_italic) << 32)
	return sum_mix(h, u64(st.font) | u64(st.font_bold) << 32)
}

@(private)
row_record :: proc(v: ^View, dc: ^draw.Context, pic: ^draw.Picture, r: ^Row, frac: [2]f32) {
	v.rows_recorded += 1
	draw.picture_begin(dc, pic)
	row_paint(v, dc, r, frac)
	draw.picture_end(dc)
}

// The face of a run.
@(private)
face_of :: proc(st: ^Style, bold, italic: bool) -> font.Font_Id {
	switch {
	case bold && italic && st.font_bold_italic != 0: return st.font_bold_italic
	case italic && st.font_italic != 0:              return st.font_italic
	case bold:                                       return st.font_bold
	}
	return st.font
}

// The row's fills, marks and runs, its top left at `pos`.
@(private)
row_paint :: proc(v: ^View, dc: ^draw.Context, r: ^Row, pos: [2]f32) {
	st, m := &v.style, &v.metrics
	at :: proc(origin: f32, col: u16, w: f32) -> f32 { return origin + f32(col) * w }
	top := pos.y
	for f in r.fills {
		draw.rect(dc, {{at(pos.x, f.from, m.cell_w), top}, {at(pos.x, f.to, m.cell_w), top + m.cell_h}}, f.selected ? st.selection : f.color)
	}
	t := m.thickness
	for k in r.marks {
		x0, x1 := at(pos.x, k.from, m.cell_w), at(pos.x, k.to, m.cell_w)
		lo := top + m.underline_at
		switch k.kind {
		case .Single:   draw.rect(dc, {{x0, lo}, {x1, lo + t}}, k.color)
		case .Double:
			draw.rect(dc, {{x0, lo - t}, {x1, lo}}, k.color)
			draw.rect(dc, {{x0, lo + t}, {x1, lo + 2 * t}}, k.color)
		case .Dotted:
			for x := x0; x < x1; x += 2 * t { draw.rect(dc, {{x, lo}, {min(x + t, x1), lo + t}}, k.color) }
		case .Dashed:
			dash := max(3 * t, math.floor(m.cell_w * 0.4))
			for x := x0; x < x1; x += 2 * dash { draw.rect(dc, {{x, lo}, {min(x + dash, x1), lo + t}}, k.color) }
		case .Curly:
			// (a wave of one period per cell, its height the underline's room)
			amp := max(t, math.floor((m.cell_h - m.underline_at) * 0.35))
			points := make([dynamic][2]f32, 0, int(x1 - x0) / 2 + 2, context.temp_allocator)
			for x := x0; x <= x1; x += max(1, m.cell_w / 8) {
				append(&points, [2]f32{x, lo + amp * 0.5 + amp * 0.5 * math.sin(2 * math.PI * (x - x0) / m.cell_w)})
			}
			draw.polyline(dc, points[:], t, k.color)
		case .Strike:   y := top + m.cell_h * 0.55; draw.rect(dc, {{x0, y}, {x1, y + t}}, k.color)
		case .Overline: draw.rect(dc, {{x0, top}, {x1, top + t}}, k.color)
		}
	}
	// (each letter a cell wide: at the face's own advance a run fell behind the grid, and the next run, at its cell,
	// left a gap after every change of colour)
	for run in r.runs {
		text := string(r.text[run.from:run.to])
		face := face_of(st, run.bold, run.italic)
		x := at(pos.x, run.col, m.cell_w)
		if run.wide {
			// (a wide grapheme centered on its two cells, whatever its face's advance)
			w := font.text_width(st.fonts, face, m.font_size, text)
			x += math.floor(max(0, 2 * m.cell_w - w) * 0.5)
		}
		draw.text_ex(dc, face, m.font_size, {x, top + m.ascent}, run.color, text, {letter_spacing = run.bold ? m.spacing_bold : m.spacing})
	}
}

@(private)
picture_free :: proc(v: ^View, pic: ^draw.Picture) {
	draw.picture_destroy(pic)
	free(pic, v.lines.allocator)
}

// Solid with the keyboard (in the shape the program asked for), hollow without it; off for half a blink.
@(private)
draw_cursor :: proc(v: ^View, dc: ^draw.Context, origin: [2]f32) {
	c := v.picture.cursor
	if !c.shown { return }
	if c.x != v.blink_at.x || c.y != v.blink_at.y { v.blink_at, v.blink_ms = {c.x, c.y}, ui.now_ms() }   // (it moved: shown at once)
	if blinks(v) && math.mod(ui.now_ms() - v.blink_ms, 2 * BLINK_MS) >= BLINK_MS { return }
	m := &v.metrics
	left, top := origin.x + f32(c.x) * m.cell_w, origin.y + f32(c.y) * m.cell_h
	w := c.wide ? 2 * m.cell_w : m.cell_w
	r := draw.Rect{{left, top}, {left + w, top + m.cell_h}}
	color := c.color
	t1 := max(1, math.round(ui.scale()))   // (a device pixel)
	switch {
	case !v.focused || c.shape == .Hollow:
		draw.rect(dc, {r.min, {r.max.x, r.min.y + t1}}, color)
		draw.rect(dc, {{r.min.x, r.max.y - t1}, r.max}, color)
		draw.rect(dc, {r.min, {r.min.x + t1, r.max.y}}, color)
		draw.rect(dc, {{r.max.x - t1, r.min.y}, r.max}, color)
	case c.shape == .Bar:       draw.rect(dc, {r.min, {r.min.x + 2 * t1, r.max.y}}, color)
	case c.shape == .Underline: draw.rect(dc, {{r.min.x, r.max.y - 2 * t1}, r.max}, color)
	case:
		color.a *= v.style.cursor_alpha
		draw.rect(dc, r, color)
	}
}
