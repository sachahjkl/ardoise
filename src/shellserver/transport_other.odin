#+build !linux
#+build !windows
package shellserver

// No transport on this system yet (macOS plugs in here: a Unix socket, as Linux, with getpeereid).

platform_runtime_dir :: proc(name: string, allocator := context.allocator) -> string { return "" }
platform_stdio_link :: proc() -> ^Link { return nil }
connect :: proc(dir: string) -> (l: ^Link, ok: bool) { return }
Listener :: struct {}
listen :: proc(dir: string) -> (ls: Listener, why: string) { return {}, "no server on this system yet" }
accept :: proc(ls: ^Listener) -> (l: ^Link, ok: bool) { return }
listen_close :: proc(ls: ^Listener) {}
detach_session :: proc() {}
make_private_dir :: proc(dir: string) {}
