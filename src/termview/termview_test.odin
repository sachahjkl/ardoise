package termview

// The view on a real libghostty-vt screen (vt_screen.odin). Without a window: the styles reach the rows, a key's echo
// builds one row, a flood of any size costs one read of the visible rows per picture, the fine scroll, a hyperlink, a
// word selected. In a headless session (software rendering): an echo records one row's picture, a frame at rest none.

import "core:fmt"
import "core:strings"
import "core:testing"
import "gt:testkit/session"
import "gt:testkit/unwatched"

@(private = "file")
feed :: proc(s: ^Screen, text: string) { screen_feed(s, transmute([]u8)text) }

@(private = "file")
screen_view :: proc(s: ^Screen, v: ^View, cols, rows: int) {
	testing_ok := screen_init(s, cols, rows)
	assert(testing_ok)
	init(v, screen_source(s), cols, rows)
	v.metrics.cell_w, v.metrics.cell_h = 8, 16
	v.rect = {{0, 0}, {f32(cols) * 8, f32(rows) * 16}}
}

@(test)
styles_reach_the_rows :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 40, 4)
	defer { destroy(&v); screen_destroy(&s) }
	feed(&s, "\x1b[1mbold\x1b[0m \x1b[3mit\x1b[0m \x1b[4:3mcurly\x1b[0m \x1b[4:2;58:2::255:0:0mdbl\x1b[0m\r\n\xe6\x97\xa5\xe6\x9c\xac x")
	testing.expect(t, refresh(&v))
	testing.expect_value(t, row_text(&v, 0), "bold it curly dbl")
	r := row_shown(&v, 0)
	// (three runs: "bold", "it", "curly dbl"; the spaces between are no run)
	testing.expect(t, r != nil && len(r.runs) == 3)
	if r == nil || len(r.runs) != 3 { return }
	testing.expect(t, r.runs[0].bold && !r.runs[0].italic)
	testing.expect(t, r.runs[1].italic)
	kinds: [dynamic]Mark_Kind
	defer delete(kinds)
	for m in r.marks { append(&kinds, m.kind) }
	testing.expect(t, len(kinds) == 2 && kinds[0] == .Curly && kinds[1] == .Double, fmt.tprint(kinds))
	testing.expect_value(t, r.marks[1].color, Color{1, 0, 0, 1})
	// a wide grapheme takes two columns: the next one starts after them
	w := row_shown(&v, 1)
	testing.expect(t, w != nil && w.runs[0].wide && w.runs[1].wide)
	testing.expect_value(t, w.runs[1].col, 2)
	testing.expect_value(t, row_text(&v, 1), "日本 x")
}

// The least damage: a frame at rest reads no row; a key's echo, the one row it changed.
@(test)
an_echo_builds_one_row :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 80, 24)
	defer { destroy(&v); screen_destroy(&s) }
	feed(&s, "line one\r\nline two\r\n$ ")
	refresh(&v)
	built := v.rows_built
	for _ in 0 ..< 3 { refresh(&v) }
	testing.expect_value(t, v.rows_built, built)
	feed(&s, "l")
	refresh(&v)
	testing.expect_value(t, v.rows_built, built + 1)
	testing.expect_value(t, row_text(&v, 2), "$ l")
}

// Coalescing: whatever was written between two pictures, a picture reads at most the visible rows (and the overscan's).
// 100 MiB written in 1600 feeds, one picture: the work of the interface does not grow with the flood.
@(test)
a_flood_costs_one_read_per_picture :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 120, 40)
	defer { destroy(&v); screen_destroy(&s) }
	line := strings.repeat("x", 119, context.temp_allocator)
	block := strings.repeat(strings.concatenate({line, "\r\n"}, context.temp_allocator), 512, context.temp_allocator)   // (64 KiB)
	refresh(&v)
	built, pictures := v.rows_built, v.refreshes
	for _ in 0 ..< 1600 { feed(&s, block) }
	testing.expect(t, screen_changed(&s))
	refresh(&v)
	testing.expect_value(t, v.refreshes, pictures + 1)
	testing.expect(t, v.rows_built - built <= 41, fmt.tprintf("%d rows built for one picture", v.rows_built - built))
	testing.expect(t, !screen_changed(&s))
}

@(test)
fine_scroll_moves_in_pixels :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 20, 5)
	defer { destroy(&v); screen_destroy(&s) }
	for i in 0 ..< 30 { feed(&s, fmt.tprintf("line %d\r\n", i)) }
	refresh(&v)
	bar0, _ := scrollbar(&v)
	scroll_pixels(&v, -5)   // (five pixels up: the rows move down, the row above shows its last five)
	bar1, _ := scrollbar(&v)
	testing.expect_value(t, bar1.offset, bar0.offset)
	testing.expect_value(t, v.fine, 5)
	scroll_pixels(&v, -20)  // (past a row: the source's rows move by one, the rest stays fine)
	bar2, _ := scrollbar(&v)
	testing.expect_value(t, bar2.offset, bar0.offset - 1)
	testing.expect_value(t, v.fine, 9)
	refresh(&v)
	testing.expect_value(t, v.picture.above, 1)
	scroll_pixels(&v, 1000)  // (to the bottom: no fine scroll there)
	testing.expect_value(t, v.fine, 0)
	scroll_bottom(&v)
	bar3, _ := scrollbar(&v)
	testing.expect_value(t, bar3.offset, bar0.offset)
}

@(test)
a_hyperlink_is_found_under_its_cells :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 40, 3)
	defer { destroy(&v); screen_destroy(&s) }
	feed(&s, "see \x1b]8;;https://example.org/a\x1b\\the site\x1b]8;;\x1b\\ now")
	refresh(&v)
	r := row_shown(&v, 0)
	testing.expect(t, r != nil && len(r.links) == 1)
	if r != nil && len(r.links) == 1 {
		testing.expect_value(t, r.links[0].from, 4)
		testing.expect_value(t, r.links[0].to, 12)
	}
	testing.expect_value(t, vt_link_at(&s, {6, 0}, context.temp_allocator), "https://example.org/a")
	testing.expect_value(t, vt_link_at(&s, {1, 0}, context.temp_allocator), "")
}

@(test)
a_double_click_selects_a_word :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 40, 3)
	defer { destroy(&v); screen_destroy(&s) }
	feed(&s, "alpha beta gamma")
	refresh(&v)
	testing.expect(t, vt_select(&s, .Word, {7, 0}))
	testing.expect_value(t, selection_text(&v, context.temp_allocator), "beta")
}

// A key typed with the kitty keyboard protocol on: the encoder says it as the program asked.
@(test)
keys_follow_the_kitty_protocol :: proc(t: ^testing.T) {
	s: Screen
	v: View
	screen_view(&s, &v, 40, 3)
	defer { destroy(&v); screen_destroy(&s) }
	testing.expect_value(t, encode_key(&v, {key = .Escape}), "\x1b")
	feed(&s, "\x1b[>1u")   // (disambiguate escape codes)
	testing.expect_value(t, encode_key(&v, {key = .Escape}), "\x1b[27u")
}

// In a window, drawn by the software renderer: rows are pictures of their content; an echo records one row; at rest none.
@(test)
an_echo_records_one_picture :: proc(t: ^testing.T) { unwatched.run(t, proc(t: ^testing.T) {
	Grid :: struct { s: Screen, v: View }
	g := new(Grid)   // (the session's draws hold its address)
	defer free(g)
	testing.expect(t, screen_init(&g.s, 80, 10))
	defer screen_destroy(&g.s)
	init(&g.v, screen_source(&g.s), 80, 10)
	defer destroy(&g.v)
	feed(&g.s, "one\r\ntwo\r\n$ ")
	s := session.start(t, {size = {800, 300}, user = g, build = proc(s: ^session.Session) {
		g := (^Grid)(s.user)
		build(&g.v, {fonts = &s.own.fonts, font = s.own.mono_font, font_bold = s.own.mono_font, font_size = 14,
			pad = 4, background = {0, 0, 0, 1}, selection = {0.2, 0.4, 0.8, 1}, faint = 0.5, cursor_alpha = 1})
	}})
	session.frames(s, 3)
	at_rest := g.v.rows_recorded
	testing.expect(t, at_rest >= 3)
	session.frames(s, 3)
	testing.expect_value(t, g.v.rows_recorded, at_rest)
	feed(&g.s, "l")
	session.frames(s, 2)
	testing.expect_value(t, g.v.rows_recorded, at_rest + 1)
}) }

// A build without the grid (a settings page over it) frees its box; the box made again on the return starts at the top
// of its scroll, and that top must not be read as the scroll bar dragged there.
@(test)
a_grid_built_again_keeps_its_scrollback_position :: proc(t: ^testing.T) { unwatched.run(t, proc(t: ^testing.T) {
	Grid :: struct { s: Screen, v: View, hidden: bool }
	g := new(Grid)   // (the session's draws hold its address)
	defer free(g)
	testing.expect(t, screen_init(&g.s, 80, 10))
	defer screen_destroy(&g.s)
	init(&g.v, screen_source(&g.s), 80, 10)
	defer destroy(&g.v)
	for i in 0 ..< 200 { feed(&g.s, fmt.tprintf("line %d\r\n", i)) }
	s := session.start(t, {size = {800, 300}, user = g, build = proc(s: ^session.Session) {
		g := (^Grid)(s.user)
		if g.hidden { return }
		build(&g.v, {fonts = &s.own.fonts, font = s.own.mono_font, font_bold = s.own.mono_font, font_size = 14,
			pad = 4, background = {0, 0, 0, 1}, selection = {0.2, 0.4, 0.8, 1}, faint = 0.5, cursor_alpha = 1})
	}})
	session.frames(s, 3)
	scroll(&g.v, -50)
	session.frames(s, 3)
	before, _ := scrollbar(&g.v)
	testing.expect(t, before.offset > 0, "scrolled into the middle of the scrollback")
	g.hidden = true
	session.frames(s, 2)
	g.hidden = false
	// (the new box gets its scroll limit only on its third frame: the frames after that are the ones that count)
	session.frames(s, 5)
	after, _ := scrollbar(&g.v)
	testing.expect_value(t, after.offset, before.offset)
}) }
