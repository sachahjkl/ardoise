package ardoisetool

// logo: ardoise's mark, drawn by the toolkit's paint package (the same bytes on every system). A school slate: a
// rounded square of warm wood, lit from its top left; inside, the slate, a deep blue-grey; on it, a prompt written in
// chalk, a chevron and a cursor. Nothing is outlined: the mark reads the same on a light and on a dark background. Small
// sizes drop the frame's bevel and the chalk's dust (detail_for), and draw the strokes thicker.
// toolbox.write_logo writes assets/logo*.png, ardoise.ico and .project/image.png from logo_draw.

import paint "gt:paint"
import toolbox "gt:toolbox"

LOGO_DIR       :: "assets"
LOGO_MASTER    :: 1024
LOGO_SIZES     :: [?]int{16, 32, 64, 128, 256}
LOGO_ICO       :: "assets/ardoise.ico"
// The drawing's own units: a square of LOGO_UNITS, scaled to the canvas.
LOGO_UNITS     :: 512.0
// The least width a size is drawn at before the toolbox shrinks it.
LOGO_DRAW_SIZE :: 512

// The frame: its margin from the square's edge, its width, its corners; the slate's corners.
FRAME_MARGIN :: 22.0
FRAME_WIDTH  :: 40.0
FRAME_RADIUS :: 70.0
SLATE_RADIUS :: 34.0

// The colours: the wood from its lit corner to its shaded one, the bevel's light, the slate, the chalk.
WOOD_LIGHT  :: 0xE3B77A
WOOD_MID    :: 0xB9803F
WOOD_DARK   :: 0x7A4A1E
BEVEL       :: 0xFFE6BD
SLATE_TOP   :: 0x3A4A52
SLATE_LOW   :: 0x1F292F
CHALK       :: 0xF4F1E8

// 2: everything (64 px and up); 1: no bevel (32 to 48); 0: no bevel and no dust, thicker strokes (16 to 24).
detail_for :: proc(size: int) -> int { return size <= 24 ? 0 : size <= 48 ? 1 : 2 }

// The picture `pixels` wide, with the detail it keeps once shrunk to `size`.
logo_draw :: proc(pixels, size: int) -> paint.Canvas {
	detail := detail_for(size)
	c := paint.canvas_make(pixels, pixels)
	k := f32(pixels) / LOGO_UNITS
	c.transform = paint.scale(paint.IDENTITY, k, k)

	// the frame: wood, lit from the top left
	outer: paint.Path
	defer paint.path_destroy(&outer)
	side: f32 = LOGO_UNITS - 2 * FRAME_MARGIN
	paint.round_rect(&outer, FRAME_MARGIN, FRAME_MARGIN, side, side, FRAME_RADIUS)
	wood := paint.linear({FRAME_MARGIN, FRAME_MARGIN}, {LOGO_UNITS - FRAME_MARGIN, LOGO_UNITS - FRAME_MARGIN}, {}, {})
	paint.set_stops(&wood, {{0, paint.hex(WOOD_LIGHT)}, {0.5, paint.hex(WOOD_MID)}, {1, paint.hex(WOOD_DARK)}})
	paint.fill(&c, outer, wood)

	if detail >= 2 {
		bevel: paint.Path
		defer paint.path_destroy(&bevel)
		paint.round_rect(&bevel, FRAME_MARGIN + 7, FRAME_MARGIN + 7, side - 14, side - 14, FRAME_RADIUS - 7)
		light := paint.linear({FRAME_MARGIN, FRAME_MARGIN}, {LOGO_UNITS / 2, LOGO_UNITS / 2}, paint.hex(BEVEL, 190), paint.hex(BEVEL, 0))
		paint.stroke(&c, bevel, {width = 5}, light)
	}

	// the slate
	at: f32 = FRAME_MARGIN + FRAME_WIDTH
	w: f32 = LOGO_UNITS - 2 * at
	slate: paint.Path
	defer paint.path_destroy(&slate)
	paint.round_rect(&slate, at, at, w, w, SLATE_RADIUS)
	paint.fill(&c, slate, paint.linear({0, at}, {0, at + w}, paint.hex(SLATE_TOP), paint.hex(SLATE_LOW)))
	paint.set_clip(&c, slate)

	// the dust a sponge left: a pale cloud low on the slate
	if detail >= 1 {
		dust: paint.Path
		defer paint.path_destroy(&dust)
		paint.ellipse(&dust, at + w * 0.08, at + w * 0.52, w * 0.84, w * 0.42)
		paint.fill(&c, dust, paint.radial({at + w * 0.5, at + w * 0.73}, w * 0.42, paint.hex(CHALK, 34), paint.hex(CHALK, 0)))
	}

	// the prompt: a chevron and a cursor, in chalk
	thick: f32 = detail == 0 ? 58 : detail == 1 ? 46 : 40
	chevron: paint.Path
	defer paint.path_destroy(&chevron)
	paint.move_to(&chevron, at + w * 0.22, at + w * 0.30)
	paint.line_to(&chevron, at + w * 0.44, at + w * 0.50)
	paint.line_to(&chevron, at + w * 0.22, at + w * 0.70)
	paint.stroke(&c, chevron, {width = thick, join = .Round, cap = .Round}, paint.solid(paint.hex(CHALK)))
	cursor: paint.Path
	defer paint.path_destroy(&cursor)
	paint.move_to(&cursor, at + w * 0.54, at + w * 0.70)
	paint.line_to(&cursor, at + w * 0.80, at + w * 0.70)
	paint.stroke(&c, cursor, {width = thick, cap = .Round}, paint.solid(paint.hex(CHALK, 235)))
	paint.reset_clip(&c)
	return c
}

// The files of the logo (the `logo` command): assets/logo*.png, ardoise.ico and .project/image.png.
logo :: proc() -> toolbox.Logo {
	@(static) sizes := LOGO_SIZES
	return {
		draw = proc(pixels, size: int, _: rawptr) -> paint.Canvas { return logo_draw(pixels, size) },
		draw_size = LOGO_DRAW_SIZE,
		dir = LOGO_DIR, master = LOGO_MASTER, sizes = sizes[:], ico = LOGO_ICO, project_image = true,
	}
}
