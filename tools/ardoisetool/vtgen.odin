package ardoisetool

// vt: src/vt/vt_gen.odin, the whole C API of libghostty-vt in Odin, made from its headers: every constant, every type
// (handles, enums, structs, unions, callbacks) and every call. Nothing is listed by hand: a binding that names what one
// program uses has to grow with each feature, and a number copied by hand still links when it moves, then sets another
// option. A type the generator cannot say stops it. The layouts are checked on the real library by src/vt's test, against
// what ghostty_type_json says of each type. (Moves to the toolkit with src/vt: src/md/infrastructure/toolkit-pieces.md.)
//   ardoisetool vt [--check] [--headers folder]

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import cli "gt:cli"

VT_GEN      :: "src/vt/vt_gen.odin"
VT_ANSI_BIT :: 15   // ghostty_mode_new: what says a mode is an ANSI one
// (headers of another build: the WebAssembly one's allocation helpers are not in the native library)
@(rodata) VT_SKIPPED_HEADERS := [?]string{"wasm.h"}

Vt_Kind :: enum u8 { Opaque, Enum, Alias, Struct, Union, Callback }

// A field, a parameter: its C type, its name, and its array length ("" none).
Vt_Field :: struct { ctype, name, count: string }

Vt_Decl :: struct {
	kind:   Vt_Kind,
	c:      string,                // GhosttyTerminalOption
	base:   string,                // an alias's C type
	fields: [dynamic]Vt_Field,     // a record's fields, a callback's parameters
	ret:    string,                // a callback's return type
}

Vt_Call :: struct { name, ret: string, params: [dynamic]Vt_Field }

Vt_Api :: struct {
	decls:     [dynamic]Vt_Decl,
	by_name:   map[string]int,
	constants: [dynamic]string,       // in the headers' order
	numbers:   map[string]i64,
	strings_:  map[string]string,     // a define that is a string ("1.0.0")
	defines:   map[string]string,
	calls:     [dynamic]Vt_Call,
}

// (a string with // in it would be cut: the headers have none outside their comments)
vt_uncomment :: proc(text: string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for i := 0; i < len(text); {
		rest := text[i:]
		switch {
		case strings.has_prefix(rest, "/*"):
			end := strings.index(rest, "*/")
			if end < 0 { return strings.to_string(b) }
			i += end + 2
		case strings.has_prefix(rest, "//"):
			end := strings.index_byte(rest, '\n')
			if end < 0 { return strings.to_string(b) }
			i += end
		case:
			strings.write_byte(&b, text[i])
			i += 1
		}
	}
	return strings.to_string(b)
}

// A number as the headers write it: 5, -3, 0x7u, 1u << 0, (GhosttyStyleFlags)(1u << 3), NAME << 2, A | B,
// ghostty_mode_new(2004, false).
vt_eval :: proc(api: ^Vt_Api, expr: string, depth := 0) -> (value: i64, ok: bool) {
	if depth > 8 { return }
	s := strings.trim_space(expr)
	if s == "" { return }
	if strings.contains_rune(s, '|') {
		for part in strings.split(s, "|", context.temp_allocator) {
			v := vt_eval(api, part, depth + 1) or_return
			value |= v
		}
		return value, true
	}
	if strings.has_prefix(s, "-") {
		v := vt_eval(api, s[1:], depth + 1) or_return
		return -v, true
	}
	if at := strings.index(s, "ghostty_mode_new("); at >= 0 {
		args := strings.split(s[at + len("ghostty_mode_new("):], ",", context.temp_allocator)
		if len(args) != 2 { return }
		v := vt_eval(api, args[0], depth + 1) or_return
		ansi: i64 = strings.contains(args[1], "true") ? 1 : 0
		return v & 0x7FFF | ansi << VT_ANSI_BIT, true
	}
	for {   // (a cast)
		open := strings.index(s, "(Ghostty")
		if open < 0 { open = strings.index(s, "(uint") }
		if open < 0 { break }
		close := strings.index_byte(s[open:], ')')
		if close < 0 { return }
		s = strings.concatenate({s[:open], s[open + close + 1:]}, context.temp_allocator)
	}
	s, _ = strings.remove_all(s, "(", context.temp_allocator)
	s, _ = strings.remove_all(s, ")", context.temp_allocator)
	parts := strings.split(s, "<<", context.temp_allocator)
	if len(parts) > 2 { return }
	for p, i in parts {
		word := strings.trim_space(p)
		v: i64
		if word != "" && word[0] >= '0' && word[0] <= '9' {
			n, parsed := strconv.parse_i64(strings.trim_right(word, "uUlL"))
			if !parsed { return }
			v = n
		} else if known, has := api.numbers[word]; has {
			v = known
		} else if body, defined := api.defines[word]; defined {
			v = vt_eval(api, body, depth + 1) or_return
		} else {
			return
		}
		value = i == 0 ? v : value << uint(v)
	}
	return value, true
}

// (the parts for C++ only, the preprocessor's lines: what is left is declarations)
@(private = "file")
vt_declarations :: proc(api: ^Vt_Api, source: string) -> string {
	text, _ := strings.replace_all(vt_uncomment(source), "\r\n", "\n", context.temp_allocator)
	text, _ = strings.replace_all(text, "\\\n", " ", context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	cplusplus := false
	for line in strings.split_lines(text, context.temp_allocator) {
		l := strings.trim_space(line)
		if strings.has_prefix(l, "#") {
			directive := strings.trim_space(l[1:])
			switch {
			case strings.has_prefix(directive, "ifdef __cplusplus"): cplusplus = true
			case strings.has_prefix(directive, "endif"):             cplusplus = false
			case strings.has_prefix(directive, "define "):
				fields := strings.fields(directive, context.temp_allocator)
				if len(fields) >= 3 && !strings.contains_rune(fields[1], '(') {
					api.defines[fields[1]] = strings.join(fields[2:], " ", context.temp_allocator)
				}
			}
			continue
		}
		if cplusplus { continue }
		strings.write_string(&b, l)
		strings.write_byte(&b, '\n')
	}
	return strings.to_string(b)
}

// The statements of a header: what ends at a semicolon outside braces.
@(private = "file")
vt_statements :: proc(text: string) -> []string {
	out := make([dynamic]string, context.temp_allocator)
	depth, from := 0, 0
	for i := 0; i < len(text); i += 1 {
		switch text[i] {
		case '{': depth += 1
		case '}':
			depth -= 1
			// (an inline function's body ends its statement: no semicolon follows it)
			if depth == 0 {
				st := strings.trim_space(text[from:i])
				brace := strings.index_byte(st, '{')
				if !strings.has_prefix(st, "typedef") && brace > 0 && strings.contains_rune(st[:brace], ')') { from = i + 1 }
			}
		case ';':
			if depth == 0 {
				s := strings.join(strings.fields(text[from:i], context.temp_allocator), " ", context.temp_allocator)
				if s != "" { append(&out, s) }
				from = i + 1
			}
		}
	}
	return out[:]
}

// "const GhosttyColorRgb* colors[4]" -> type "const GhosttyColorRgb*", name "colors", count "4". A lone type
// (a parameter with no name) has no name.
@(private = "file")
vt_field :: proc(decl: string) -> (f: Vt_Field) {
	d := strings.trim_space(decl)
	if open := strings.index_byte(d, '['); open >= 0 {
		close := strings.index_byte(d, ']')
		f.count = strings.trim_space(d[open + 1:close])
		d = strings.trim_space(d[:open])
	}
	at := len(d)
	for at > 0 && vt_is_word(d[at - 1]) { at -= 1 }
	head := strings.trim_space(d[:at])
	if head == "" || head == "const" || head == "struct" {   // (a type alone: void, GhosttyTerminal)
		f.ctype = d
		return
	}
	f.ctype, f.name = head, d[at:]
	return
}

vt_is_word :: proc(c: u8) -> bool { return c == '_' || c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' }

@(private = "file")
vt_add :: proc(api: ^Vt_Api, d: Vt_Decl) {
	if d.c in api.by_name { return }
	api.by_name[d.c] = len(api.decls)
	append(&api.decls, d)
}

@(private = "file")
vt_record :: proc(api: ^Vt_Api, kind: Vt_Kind, name, inner: string) -> Vt_Decl {
	d := Vt_Decl{kind = kind, c = name, fields = make([dynamic]Vt_Field, context.temp_allocator)}
	for line in strings.split(inner, ";", context.temp_allocator) {
		l := strings.trim_space(line)
		if l == "" { continue }
		// ("uint16_t x, y": one type, several names)
		parts := strings.split(l, ",", context.temp_allocator)
		first := vt_field(parts[0])
		append(&d.fields, first)
		for extra in parts[1:] {
			e := vt_field(strings.concatenate({"int ", strings.trim_space(extra)}, context.temp_allocator))
			append(&d.fields, Vt_Field{ctype = first.ctype, name = e.name, count = e.count})
		}
	}
	return d
}

@(private = "file")
vt_params :: proc(list: string) -> [dynamic]Vt_Field {
	out := make([dynamic]Vt_Field, context.temp_allocator)
	for p in strings.split(list, ",", context.temp_allocator) {
		arg := strings.trim_space(p)
		if arg == "" || arg == "void" { continue }
		append(&out, vt_field(arg))
	}
	return out
}

// One header's declarations, into the API.
vt_read :: proc(api: ^Vt_Api, source: string) {
	for s in vt_statements(vt_declarations(api, source)) {
		st := s
		if dep := strings.index(st, "GHOSTTY_DEPRECATED("); dep >= 0 {
			close := strings.index_byte(st[dep:], ')')
			st = strings.concatenate({st[:dep], st[dep + close + 1:]}, context.temp_allocator)
		}
		if at := strings.index(st, "GHOSTTY_API"); at >= 0 {
			decl := strings.trim_space(st[at + len("GHOSTTY_API"):])
			open := strings.index_byte(decl, '(')
			close := strings.last_index_byte(decl, ')')
			if open < 0 || close < open { continue }
			head := vt_field(decl[:open])
			append(&api.calls, Vt_Call{name = head.name, ret = head.ctype, params = vt_params(decl[open + 1:close])})
			continue
		}
		// (a struct defined apart from its typedef: "typedef struct X X;" first, "struct X { ... };" later)
		if strings.has_prefix(st, "struct ") && strings.contains_rune(st, '{') && !strings.has_suffix(strings.trim_space(st), ")") {
			open := strings.index_byte(st, '{')
			name := strings.trim_space(st[len("struct "):open])
			if at, known := api.by_name[name]; known && api.decls[at].kind == .Opaque {
				d := vt_record(api, .Struct, name, st[open + 1:strings.last_index_byte(st, '}')])
				api.decls[at] = d
			}
			continue
		}
		if !strings.has_prefix(st, "typedef ") { continue }
		body := strings.trim_space(st[len("typedef "):])
		if open := strings.index_byte(body, '{'); open >= 0 {
			close := strings.last_index_byte(body, '}')
			name := strings.trim_space(body[close + 1:])
			inner := body[open + 1:close]
			switch {
			case strings.has_prefix(body, "enum"):
				vt_add(api, {kind = .Enum, c = name})
				next: i64 = 0
				for item in strings.split(inner, ",", context.temp_allocator) {
					word := strings.trim_space(item)
					if word == "" { continue }
					item_name := word
					if eq := strings.index_byte(word, '='); eq >= 0 {
						item_name = strings.trim_space(word[:eq])
						v, known := vt_eval(api, word[eq + 1:])
						if !known { continue }   // (the _MAX_VALUE that sizes an enum)
						next = v
					}
					api.numbers[item_name] = next
					append(&api.constants, item_name)
					next += 1
				}
			case strings.has_prefix(body, "struct"), strings.has_prefix(body, "union"):
				vt_add(api, vt_record(api, strings.has_prefix(body, "union") ? .Union : .Struct, name, inner))
			}
			continue
		}
		if at := strings.index(body, "(*"); at >= 0 {
			close := strings.index_byte(body[at:], ')')
			name := strings.trim_space(body[at + 2:at + close])
			rest := body[at + close + 1:]
			open := strings.index_byte(rest, '(')
			end := strings.last_index_byte(rest, ')')
			vt_add(api, {kind = .Callback, c = name, ret = strings.trim_space(body[:at]), fields = vt_params(rest[open + 1:end])})
			continue
		}
		f := vt_field(body)
		if strings.contains(f.ctype, "struct") || strings.contains_rune(f.ctype, '*') {
			vt_add(api, {kind = .Opaque, c = f.name})   // (a handle: a pointer to a struct the headers never open)
		} else {
			vt_add(api, {kind = .Alias, c = f.name, base = f.ctype})
		}
	}
}

// GhosttyTerminalScrollViewport -> Terminal_Scroll_Viewport.
vt_type_name :: proc(c: string) -> string {
	s := strings.trim_prefix(c, "Ghostty")
	b := strings.builder_make(context.temp_allocator)
	for i in 0 ..< len(s) {
		ch := s[i]
		if i > 0 && ch >= 'A' && ch <= 'Z' {
			prev := s[i - 1]
			if prev >= 'a' && prev <= 'z' || prev >= '0' && prev <= '9' { strings.write_byte(&b, '_') }
		}
		strings.write_byte(&b, ch)
	}
	return strings.to_string(b)
}

@(private = "file", rodata)
VT_KEYWORDS := [?]string{
	"map", "proc", "in", "not_in", "context", "dynamic", "struct", "union", "enum", "bit_set", "distinct", "using", "cast",
	"transmute", "auto_cast", "defer", "when", "where", "matrix", "or_else", "or_return", "package", "import", "foreign",
	"typeid", "do", "if", "for", "switch", "case", "return", "break", "continue", "fallthrough", "nil", "true", "false",
}

vt_word :: proc(name: string) -> string {
	for k in VT_KEYWORDS { if name == k { return strings.concatenate({name, "_"}, context.temp_allocator) } }
	return name
}

Vt_Place :: enum u8 { Param, Field, Return }

// A C type as Odin says it. "": none (void).
vt_type :: proc(api: ^Vt_Api, c: string, place: Vt_Place) -> (odin: string, ok: bool) {
	stars := strings.count(c, "*")
	base, _ := strings.remove_all(c, "*", context.temp_allocator)
	words := strings.fields(base, context.temp_allocator)
	kept := make([dynamic]string, context.temp_allocator)
	for w in words { if w != "const" && w != "struct" && w != "unsigned" && w != "signed" { append(&kept, w) } }
	if len(kept) != 1 { return }
	base = kept[0]
	plain: string
	switch base {
	case "void":      plain = ""
	case "bool":      plain = "bool"
	case "char":      plain = "u8"
	case "int":       plain = "i32"
	case "float":     plain = "f32"
	case "double":    plain = "f64"
	case "size_t":    plain = "uint"
	case "intptr_t":  plain = "int"
	case "uintptr_t": plain = "uintptr"
	case "int8_t", "int16_t", "int32_t", "int64_t", "uint8_t", "uint16_t", "uint32_t", "uint64_t":
		plain = strings.concatenate({strings.has_prefix(base, "u") ? "u" : "i", strings.trim_suffix(strings.trim_prefix(strings.trim_prefix(base, "u"), "int"), "_t")}, context.temp_allocator)
	case:
		if !(base in api.by_name) { return }
		plain = vt_type_name(base)
	}
	switch stars {
	case 0:
		return plain, true
	case 1:
		switch {
		case plain == "":                                   return "rawptr", true
		case base == "char" && place != .Param:             return "cstring", true
		case plain == "u8":                                 return "[^]u8", true
		}
		return strings.concatenate({"^", plain}, context.temp_allocator), true
	case 2:
		switch plain {
		case "":   return "^rawptr", true
		case "u8": return "^[^]u8", true
		}
		return strings.concatenate({"^^", plain}, context.temp_allocator), true
	}
	return
}

@(private = "file")
vt_signature :: proc(api: ^Vt_Api, params: []Vt_Field, ret: string, bad: ^[dynamic]string, what: string) -> string {
	args := make([dynamic]string, context.temp_allocator)
	for p, i in params {
		t, known := vt_type(api, p.ctype, .Param)
		if !known { append(bad, fmt.tprintf("%s: no Odin type for %s", what, p.ctype)); continue }
		name := p.name != "" ? vt_word(p.name) : fmt.tprintf("p%d", i)
		append(&args, fmt.tprintf("%s: %s", name, t))
	}
	r, known := vt_type(api, ret, .Return)
	if !known { append(bad, fmt.tprintf("%s: no Odin type for its result %s", what, ret)) }
	arrow := r != "" ? fmt.tprintf(" -> %s", r) : ""
	return fmt.tprintf("(%s)%s", strings.join(args[:], ", ", context.temp_allocator), arrow)
}

// The file, or every name that stops it.
vt_generate :: proc(api: ^Vt_Api, commit: string) -> (text: string, problems: []string) {
	bad := make([dynamic]string, context.temp_allocator)
	b := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&b, "// Made by ardoisetool vt from the headers of libghostty-vt at %s: not to be edited.\n", commit)
	strings.write_string(&b, "// What it holds: tools/ardoisetool/vtgen.odin. What is written by hand around it: vt.odin.\n")
	strings.write_string(&b, "package vt\n\n")
	strings.write_string(&b, "when ODIN_OS == .Windows {\n\tforeign import lib { \"../../build/vt/ghostty-vt-static.lib\", \"../../ext/gui_toolkit/build/native/gt_native.lib\", \"system:ntdll.lib\" }\n} else {\n\tforeign import lib \"../../build/vt/libghostty-vt.a\"\n}\n\n")

	// the constants: every enumerator, then every define that is a number or a string
	for name in api.constants {
		if strings.has_suffix(name, "_MAX_VALUE") { continue }
		fmt.sbprintf(&b, "%s :: %d\n", strings.trim_prefix(name, "GHOSTTY_"), api.numbers[name])
	}
	define_names := make([dynamic]string, context.temp_allocator)
	for name in api.defines { if strings.has_prefix(name, "GHOSTTY_") { append(&define_names, name) } }
	slice.sort(define_names[:])
	for name in define_names {
		if name in api.numbers { continue }
		body := strings.trim_space(api.defines[name])
		if strings.has_prefix(body, "\"") && strings.has_suffix(body, "\"") && len(body) >= 2 {
			fmt.sbprintf(&b, "%s :: %s\n", strings.trim_prefix(name, "GHOSTTY_"), body)
			continue
		}
		if v, known := vt_eval(api, body); known {
			fmt.sbprintf(&b, "%s :: %d\n", strings.trim_prefix(name, "GHOSTTY_"), v)
		}
	}

	// the types
	strings.write_byte(&b, '\n')
	for d in api.decls {
		name := vt_type_name(d.c)
		switch d.kind {
		case .Opaque:   fmt.sbprintf(&b, "%s :: distinct rawptr\n", name)
		case .Enum:     fmt.sbprintf(&b, "%s :: distinct i32\n", name)
		case .Alias:
			t, known := vt_type(api, d.base, .Field)
			if !known { append(&bad, fmt.tprintf("%s: no Odin type for %s", d.c, d.base)); continue }
			fmt.sbprintf(&b, "%s :: %s\n", name, t)
		case .Callback:
			fmt.sbprintf(&b, "%s :: #type proc \"c\" %s\n", name, vt_signature(api, d.fields[:], d.ret, &bad, d.c))
		case .Struct, .Union:
			fmt.sbprintf(&b, "%s :: struct %s{{\n", name, d.kind == .Union ? "#raw_union " : "")
			for f in d.fields {
				t, known := vt_type(api, f.ctype, .Field)
				if !known { append(&bad, fmt.tprintf("%s.%s: no Odin type for %s", d.c, f.name, f.ctype)); continue }
				if f.count != "" {
					n, counted := vt_eval(api, f.count)
					if !counted { append(&bad, fmt.tprintf("%s.%s: what length is %s?", d.c, f.name, f.count)); continue }
					t = fmt.tprintf("[%d]%s", n, t)
				}
				fmt.sbprintf(&b, "\t%s: %s,\n", vt_word(f.name), t)
			}
			strings.write_string(&b, "}\n")
		}
	}

	// the calls
	strings.write_string(&b, "\n@(default_calling_convention = \"c\", link_prefix = \"ghostty_\")\nforeign lib {\n")
	for c in api.calls {
		if !strings.has_prefix(c.name, "ghostty_") { append(&bad, fmt.tprintf("%s: not a ghostty_ call", c.name)); continue }
		fmt.sbprintf(&b, "\t%s :: proc%s ---\n", strings.trim_prefix(c.name, "ghostty_"), vt_signature(api, c.params[:], c.ret, &bad, c.name))
	}
	strings.write_string(&b, "}\n")

	// what the test checks against the library's own description of its types
	strings.write_string(&b, "\n// Every record, for layout_test.odin: its C name and its Odin type.\n@(rodata)\nLAYOUTS := [?]Layout{\n")
	for d in api.decls {
		if d.kind != .Struct && d.kind != .Union { continue }
		fmt.sbprintf(&b, "\t{{%q, %s}},\n", d.c, vt_type_name(d.c))
	}
	strings.write_string(&b, "}\n")
	return strings.to_string(b), bad[:]
}

run_vt :: proc(args: []string) -> cli.Exit {
	folder := VT_HEADERS
	check := false
	for i := 0; i < len(args); i += 1 {
		switch {
		case args[i] == "--check":
			check = true
		case args[i] == "--headers" && i + 1 < len(args):
			i += 1
			folder = args[i]
		case:
			fmt.eprintfln("vt: what is %s?", args[i])
			return .Usage
		}
	}
	return vt_gen_run(folder, check) ? .Done : .Failed
}

// (`check`: the file must be what these headers make)
vt_gen_run :: proc(folder: string, check: bool) -> bool {
	files := make([dynamic]string, context.temp_allocator)
	files_under(folder, &files)
	slice.sort(files[:])
	api: Vt_Api
	api.decls = make([dynamic]Vt_Decl, context.temp_allocator)
	api.by_name = make(map[string]int, context.temp_allocator)
	api.constants = make([dynamic]string, context.temp_allocator)
	api.numbers = make(map[string]i64, context.temp_allocator)
	api.strings_ = make(map[string]string, context.temp_allocator)
	api.defines = make(map[string]string, context.temp_allocator)
	api.calls = make([dynamic]Vt_Call, context.temp_allocator)
	// (types.h first: every other header names its types; then the rest in order)
	ordered := make([dynamic]string, context.temp_allocator)
	for f in files { if strings.has_suffix(f, "/types.h") || strings.has_suffix(f, "\\types.h") { append(&ordered, f) } }
	outer: for f in files {
		if !strings.has_suffix(f, ".h") || strings.has_suffix(f, "/types.h") || strings.has_suffix(f, "\\types.h") { continue }
		for skip in VT_SKIPPED_HEADERS { if strings.has_suffix(f, skip) { continue outer } }
		append(&ordered, f)
	}
	// (two passes: an enumerator may name a define of a header read later)
	for f in ordered { vt_declarations(&api, read_text(f)) }
	for f in ordered { vt_read(&api, read_text(f)) }
	if len(api.calls) == 0 { fmt.eprintfln("vt: no headers in %s: ardoisetool build first", folder); return false }
	text, problems := vt_generate(&api, GHOSTTY_COMMIT)
	if len(problems) > 0 {
		for p in problems { fmt.eprintfln("vt: %s", p) }
		return false
	}
	if check {
		now, _ := strings.replace_all(read_text(VT_GEN), "\r\n", "\n", context.temp_allocator)
		if now != text { fmt.eprintfln("vt: %s is not what these headers make: ardoisetool vt", VT_GEN); return false }
		fmt.printfln("vt: %s is what the headers make", VT_GEN)
		return true
	}
	if !make_folder("src/vt") { return false }
	if os.write_entire_file(VT_GEN, transmute([]byte)text) != nil { fmt.eprintfln("vt: cannot write %s", VT_GEN); return false }
	fmt.printfln("vt: %s written (%d calls, %d types)", VT_GEN, len(api.calls), len(api.decls))
	return true
}
