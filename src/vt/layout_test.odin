package vt

// The binding's records against the library's own description of its types (ghostty_type_json): the size of each, and
// the offset of each of its fields. vt_gen.odin is made from the headers; this says that Odin lays it out as C does.

import "base:runtime"
import "core:encoding/json"
import "core:strings"
import "core:testing"

@(test)
layouts_are_the_library_s :: proc(t: ^testing.T) {
	doc, err := json.parse_string(string(type_json()), allocator = context.temp_allocator)
	testing.expect_value(t, err, nil)
	types := doc.(json.Object)["types"].(json.Object)
	checked := 0
	for l in LAYOUTS {
		entry, known := types[l.c].(json.Object)
		if !testing.expectf(t, known, "%s: not described by the library", l.c) { continue }
		ti := runtime.type_info_base(type_info_of(l.type))
		testing.expectf(t, i64(entry["size"].(json.Float)) == i64(ti.size), "%s: %d bytes, the library says %v", l.c, ti.size, entry["size"])
		fields, has := entry["fields"].(json.Object)
		if !has { continue }
		s, is_struct := ti.variant.(runtime.Type_Info_Struct)
		if !testing.expectf(t, is_struct, "%s: not a struct in Odin", l.c) { continue }
		for i in 0 ..< int(s.field_count) {
			name := strings.trim_suffix(s.names[i], "_")
			f, described := fields[name].(json.Object)
			if !described { f, described = fields[s.names[i]].(json.Object) }
			if !testing.expectf(t, described, "%s.%s: not a field the library has", l.c, name) { continue }
			testing.expectf(t, i64(f["offset"].(json.Float)) == i64(s.offsets[i]), "%s.%s: at %d, the library says %v", l.c, name, s.offsets[i], f["offset"])
		}
		checked += 1
	}
	testing.expect(t, checked > 50)
}

// A terminal takes bytes and shows them: the smallest proof that the library links and runs.
@(test)
terminal_prints :: proc(t: ^testing.T) {
	term: Terminal
	testing.expect_value(t, terminal_new(nil, &term, 20, 4), Result(SUCCESS))
	defer terminal_free(term)
	hello := "hello\r\nworld"
	terminal_vt_write(term, raw_data(hello), len(hello))
	x: u16
	testing.expect_value(t, terminal_get(term, TERMINAL_DATA_CURSOR_X, &x), Result(SUCCESS))
	testing.expect_value(t, x, 5)
	f: Formatter
	testing.expect_value(t, formatter_terminal_new(nil, &f, term), Result(SUCCESS))
	defer formatter_free(f)
	out := make([dynamic]u8, context.temp_allocator)
	testing.expect_value(t, formatter_format(f, writer_of(&out)), Result(SUCCESS))
	testing.expect(t, strings.contains(string(out[:]), "hello\nworld"))
}
