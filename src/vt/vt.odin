// gt:vt (in ardoise until it moves to the toolkit): libghostty-vt, Ghostty's terminal emulation, in Odin. Its whole C
// API is in vt_gen.odin, made from the library's headers by `ardoisetool vt`: the names lose their ghostty_ and
// GHOSTTY_ prefixes (vt.terminal_new, vt.TERMINAL_OPT_USERDATA, vt.Render_State_Colors). This file holds what the
// headers write as macros and inline functions, and a few helpers. The library has no threads: a terminal is used by
// one thread at a time, which its owner guards. Docs: the library's own, https://lib.ghostty.org/vt/.
package vt

import "base:runtime"

// A record of the binding and its Odin type: layout_test.odin checks each against what the library says of it.
Layout :: struct { c: string, type: typeid }

// GHOSTTY_MODE_*: a mode's number, and whether it is an ANSI mode (else a DEC private one). (modes.h's ghostty_mode_new.)
mode_new :: proc "contextless" (value: u16, ansi: bool) -> Mode { return Mode(value & 0x7FFF | (ansi ? 0x8000 : 0)) }
mode_value :: proc "contextless" (m: Mode) -> u16 { return u16(m) & 0x7FFF }
mode_ansi :: proc "contextless" (m: Mode) -> bool { return u16(m) & 0x8000 != 0 }

// A sized struct ready to be given: its `size` field set, as the library asks of every struct that may grow.
sized :: proc "contextless" ($T: typeid) -> (t: T) {
	t.size = size_of(T)
	return
}

// The library's bytes as Odin's, valid as long as the library says they are (most often: until the next call).
text :: proc "contextless" (s: String) -> string { return s.ptr == nil ? "" : string(s.ptr[:s.len]) }

// Odin's bytes for the library, for the length of a call.
string_of :: proc "contextless" (s: string) -> String { return {ptr = raw_data(s), len = uint(len(s))} }

// A colour of the library as 0xRRGGBB.
rgb :: proc "contextless" (c: Color_Rgb) -> u32 { return u32(c.r) << 16 | u32(c.g) << 8 | u32(c.b) }
rgb_of :: proc "contextless" (x: u32) -> Color_Rgb { return {u8(x >> 16), u8(x >> 8), u8(x)} }

// A writer that appends to a dynamic array of bytes (snapshot_encode, formatter_format).
writer_of :: proc(out: ^[dynamic]u8) -> Writer {
	return {write = writer_append, userdata = out}
}

@(private = "file")
writer_append :: proc "c" (userdata: rawptr, data: [^]u8, len: uint) -> bool {
	out := (^[dynamic]u8)(userdata)
	context = runtime.default_context()
	context.allocator = out.allocator
	append(out, ..data[:len])
	return true
}
