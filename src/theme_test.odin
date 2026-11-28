package ardoise

import "core:encoding/json"
import "core:testing"
import config "gt:config"
import prefs_page "gt:prefs_page"
import session "gt:testkit/session"
import "gt:ui"
import vt "vt"

@(private = "file")
is_neutral_rgb :: proc(rgba: u32) -> bool {
	r := rgba >> 24 & 0xff
	g := rgba >> 16 & 0xff
	b := rgba >> 8 & 0xff
	return r == g && g == b
}

@(private = "file")
contrast_ratio :: proc(a, b: u32) -> f64 {
	ca, cb := vt.rgb_of(a), vt.rgb_of(b)
	return vt.color_contrast(&ca, &cb)
}

// Terminal is the default theme; Ardoise stays selectable right after it, before the toolkit's themes.
@(test)
default_theme_is_terminal_and_ardoise_remains_selectable :: proc(t: ^testing.T) {
	list := themes()
	testing.expect(t, len(list) == len(ui.THEMES) + 2)
	testing.expect_value(t, list[0].name, "Terminal")
	testing.expect_value(t, list[1].name, "Ardoise")

	p: config.Prefs
	rest, problems := prefs_open(&p, nil, read_file = false, descriptions = context.temp_allocator)
	defer { delete(rest); delete(problems); config.prefs_destroy(&p) }
	s := prefs_read(&p)
	defer settings_free(&s)
	testing.expect_value(t, s.look.theme, "Terminal")

	_, at_term, ok_term := ui.theme_find(list, "Terminal")
	_, at_ard, ok_ard := ui.theme_find(list, "Ardoise")
	testing.expect(t, ok_term && at_term == 0)
	testing.expect(t, ok_ard && at_ard == 1)
}

// Terminal's surfaces and texts are strictly neutral (zero blue tint), and every visible ANSI colour meets WCAG AA.
@(test)
terminal_theme_is_neutral_and_high_contrast :: proc(t: ^testing.T) {
	for step in THEME_TERMINAL.dark.steps {
		testing.expectf(t, is_neutral_rgb(step), "dark surface 0x%08x is not neutral", step)
	}
	for txt in THEME_TERMINAL.dark.texts {
		testing.expectf(t, is_neutral_rgb(txt), "dark text 0x%08x is not neutral", txt)
	}
	for step in THEME_TERMINAL.light.steps {
		testing.expectf(t, is_neutral_rgb(step), "light surface 0x%08x is not neutral", step)
	}
	for txt in THEME_TERMINAL.light.texts {
		testing.expectf(t, is_neutral_rgb(txt), "light text 0x%08x is not neutral", txt)
	}

	dark_shown := ui.Theme_Shown{def = THEME_TERMINAL, light = false}
	dark := term_colors(&dark_shown)
	testing.expect_value(t, dark.background, u32(0x0c0c0c))
	testing.expect_value(t, dark.foreground, u32(0xdcdcdc))
	testing.expect_value(t, dark.cursor, u32(0xd8d8d8))
	testing.expect(t, dark.dark)
	testing.expectf(t, contrast_ratio(dark.foreground, dark.background) >= 12.0, "dark fg contrast %.2f", contrast_ratio(dark.foreground, dark.background))
	for i in 1 ..< 16 {
		ratio := contrast_ratio(dark.palette[i], dark.background)
		testing.expectf(t, ratio >= 4.5, "dark ANSI %d (0x%06x) contrast %.2f < 4.5", i, dark.palette[i], ratio)
	}

	light_shown := ui.Theme_Shown{def = THEME_TERMINAL, light = true}
	light := term_colors(&light_shown)
	testing.expect_value(t, light.background, u32(0xf8f8f8))
	testing.expect_value(t, light.foreground, u32(0x1a1a1a))
	testing.expect_value(t, light.cursor, u32(0x242424))
	testing.expect(t, !light.dark)
	testing.expectf(t, contrast_ratio(light.foreground, light.background) >= 12.0, "light fg contrast %.2f", contrast_ratio(light.foreground, light.background))
	for i in 0 ..< 16 {
		ratio := contrast_ratio(light.palette[i], light.background)
		testing.expectf(t, ratio >= 4.5, "light ANSI %d (0x%06x) contrast %.2f < 4.5", i, light.palette[i], ratio)
	}
}

// Overriding [Terminal] in themes.txt derives ANSI colours from the user's edited Theme_Colors instead of hardcoding.
@(test)
terminal_theme_override_respects_user_colors :: proc(t: ^testing.T) {
	edited := THEME_TERMINAL
	edited.dark.hues[5] = 0xaa2244ff
	shown := ui.Theme_Shown{def = edited, light = false}
	c := term_colors(&shown)
	testing.expect_value(t, c.palette[1], u32(0xaa2244))
}

// Switching appearance.theme in settings switches between Terminal (#0C0C0C) and Ardoise (#1C2428) live.
@(test)
switching_theme_in_settings_updates_terminal_colors :: proc(t: ^testing.T) {
	s, app := start_ui(t)
	session.frames(s, 2)
	testing.expect_value(t, app.theme_shown.def.name, "Terminal")
	testing.expect_value(t, app.colors.background, u32(0x0c0c0c))

	pref_set_string(app, prefs_page.THEME_PREF, "Ardoise")
	session.frames(s, 2)
	testing.expect_value(t, app.theme_shown.def.name, "Ardoise")
	testing.expect_value(t, app.colors.background, u32(0x1c2428))

	pref_set_string(app, prefs_page.THEME_PREF, "Terminal")
	session.frames(s, 2)
	testing.expect_value(t, app.theme_shown.def.name, "Terminal")
	testing.expect_value(t, app.colors.background, u32(0x0c0c0c))
}

// The theme Ardoise sends to Rex is one JSON object: a stray brace makes the server drop the whole control connection.
@(test)
rex_theme_args_are_one_json_object :: proc(t: ^testing.T) {
	for light in ([2]bool{false, true}) {
		shown := ui.Theme_Shown{def = THEME_TERMINAL, light = light}
		c := term_colors(&shown)
		raw := term_colors_rex_json(&c)
		v, err := json.parse_string(raw, allocator = context.temp_allocator)
		testing.expectf(t, err == nil, "set_theme args are not JSON (%v): %s", err, raw)
		obj, ok := v.(json.Object)
		testing.expect(t, ok)
		pal, has := obj["palette"].(json.Array)
		testing.expect(t, has && len(pal) == 256)
	}
}
