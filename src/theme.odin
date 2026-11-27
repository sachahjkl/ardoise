package ardoise

// The look: ardoise's own theme first (a slate and chalk, a wood accent; a paper light), then the toolkit's. A pane's
// colours follow the theme shown: its background and text the theme's, the 16 named colours its hues, the cube and the
// greys made between them (libghostty-vt's palette_generate). The server is given them too (theme.set): it answers the
// programs that ask (OSC 10, 11, 4) and the colour scheme report (mode 2031) with what the person sees.

import "core:fmt"
import "core:strings"
import "gt:ui"
import vt "vt"

THEME_ARDOISE :: ui.Theme_Def{"Ardoise",
	{{0x161d21ff, 0x1c2428ff, 0x222c31ff, 0x222c31ff, 0x2b363cff, 0x354248ff}, {0x5d6b72ff, 0x93a2a8ff, 0xe9e6dcff, 0xfbf8efff},
		{0xe3b77aff, 0x8fb4d9ff, 0xb7a3d6ff, 0x8cc28cff, 0xe9c46aff, 0xe57a6aff, 0x84c6c6ff, 0xd99aa8ff}},
	{{0xeeebe3ff, 0xf7f5efff, 0xffffffff, 0xffffffff, 0xf0ede5ff, 0xe1ddd2ff}, {0xa29d92ff, 0x6c675dff, 0x1f292fff, 0x000000ff},
		{0x9a6526ff, 0x2f6497ff, 0x6a50a0ff, 0x2f7d3cff, 0xa77a10ff, 0xc23b2bff, 0x237878ff, 0xa64a62ff}},
	.Both, nil, false, 0, {}}

themes :: proc() -> []ui.Theme_Def {
	@(static) list: [len(ui.THEMES) + 1]ui.Theme_Def
	if list[0].name == "" {
		list[0] = THEME_ARDOISE
		copy(list[1:], ui.THEMES[:])
	}
	return list[:]
}

// A pane's colours, from the theme shown: 0xRRGGBB.
Term_Colors :: struct {
	background, foreground, cursor: u32,
	palette: [256]u32,
	dark:    bool,
}

@(private = "file") rgb24 :: proc(x: u32) -> u32 { return x >> 8 }   // (0xRRGGBBAA)

term_colors :: proc(shown: ^ui.Theme_Shown) -> (t: Term_Colors) {
	c := shown.light ? shown.def.light : shown.def.dark
	t.dark = !shown.light
	t.background, t.foreground = rgb24(c.steps[1]), rgb24(c.texts[2])
	t.cursor = rgb24(c.hues[0])
	h := c.hues   // (accent, blue, purple, green, yellow, red, cyan, rose)
	named := [16]u32{
		c.steps[4], h[5], h[3], h[4], h[1], h[2], h[6], c.texts[1],
		c.texts[0], h[5], h[3], h[4], h[1], h[2], h[6], c.texts[3],
	}
	for x, i in named {
		v := rgb24(x)
		// (the bright eight: a step toward white on a dark page, toward black on a light one)
		if i >= 9 && i <= 14 {
			r, g, b := f32(v >> 16 & 0xff), f32(v >> 8 & 0xff), f32(v & 0xff)
			if t.dark { r, g, b = r + (255 - r) * 0.25, g + (255 - g) * 0.25, b + (255 - b) * 0.25 } else { r, g, b = r * 0.8, g * 0.8, b * 0.8 }
			v = u32(r) << 16 | u32(g) << 8 | u32(b)
		}
		t.palette[i] = v
	}
	pal: [256]vt.Color_Rgb
	for i in 0 ..< 16 { pal[i] = vt.rgb_of(t.palette[i]) }
	keep: vt.Color_Palette_Mask
	keep.bits[0] = 0xffff
	bg, fg := vt.rgb_of(t.background), vt.rgb_of(t.foreground)
	vt.color_palette_generate(&pal[0], &keep, &bg, &fg, false, &pal[0])
	for i in 16 ..< 256 { t.palette[i] = vt.rgb(pal[i]) }
	return
}

// The theme.set request's parameters.
term_colors_json :: proc(t: ^Term_Colors) -> string {
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, `{{"background":%d,"foreground":%d,"cursor":%d,"dark":%v,"palette":[`, t.background, t.foreground, t.cursor, t.dark)
	for x, i in t.palette {
		if i > 0 { strings.write_byte(&b, ',') }
		fmt.sbprintf(&b, "%d", x)
	}
	strings.write_string(&b, "]}")
	return strings.to_string(b)
}
