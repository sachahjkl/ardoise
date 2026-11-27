#+build !linux
#+build !windows
package pty

// No backend on this system yet (macOS plugs in here): every start says .Unsupported.

Pty :: struct {}

start :: proc(o: Options, allocator := context.allocator) -> (p: ^Pty, err: Error) { return nil, .Unsupported }
read :: proc(p: ^Pty, buf: []u8) -> (n: int, ok: bool) { return 0, false }
write :: proc(p: ^Pty, data: []u8) -> bool { return false }
resize :: proc(p: ^Pty, cols, rows: u16, cell_w: u16 = 0, cell_h: u16 = 0) -> bool { return false }
interrupt :: proc(p: ^Pty) {}
hangup :: proc(p: ^Pty) {}
wait :: proc(p: ^Pty) -> Exit { return {} }
exited :: proc(p: ^Pty) -> (e: Exit, done: bool) { return {}, true }
destroy :: proc(p: ^Pty) {}
process_id :: proc(p: ^Pty) -> int { return 0 }
foreground :: proc(p: ^Pty, allocator := context.allocator) -> (f: Foreground, ok: bool) { return }
shell_dir :: proc(p: ^Pty, allocator := context.allocator) -> string { return "" }
default_shell :: proc(allocator := context.allocator) -> string { return "/bin/sh" }
environment_now :: proc(allocator := context.allocator) -> []string { return nil }
