package vt

// libghostty-vt ships no PNG decoder: a kitty image sent as PNG is rejected unless the program installs one. This is
// the toolkit's (gt:png), installed once per process, before any terminal is used by two threads (sys_set is not
// thread-safe): the server and the window call it at their start.

import "base:runtime"
import "core:sync"
import png "gt:png"

@(private = "file") png_once: sync.Once

png_decoder_install :: proc() {
	sync.once_do(&png_once, proc() { sys_set(SYS_OPT_DECODE_PNG, rawptr(png_decode)) })
}

@(private = "file")
png_decode :: proc "c" (userdata: rawptr, allocator: ^Allocator, data: [^]u8, data_len: uint, out: ^Sys_Image) -> bool {
	context = runtime.default_context()
	rgba, w, h, ok := png.decode(data[:data_len], context.temp_allocator)
	defer free_all(context.temp_allocator)
	if !ok || w <= 0 || h <= 0 { return false }
	n := uint(w * h * 4)
	buf := alloc(allocator, n)
	if buf == nil { return false }
	copy(buf[:n], rgba[:n])
	out^ = {width = u32(w), height = u32(h), data = buf, data_len = n}
	return true
}
