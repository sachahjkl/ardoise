package shellserver

// Where a server listens and how a client reaches it. A personal server per account and machine: its address is a
// folder of its own (Linux: $XDG_RUNTIME_DIR/ardoise, 0700, its socket in it; Windows: a named pipe the account alone
// may open). ARDOISE_RUNTIME_DIR names another folder: a test's server, never the person's. The platform's part is in
// transport_linux.odin and transport_windows.odin; transport_other.odin is where macOS plugs in.

import "core:os"
import "core:strings"

RUNTIME_ENV :: "ARDOISE_RUNTIME_DIR"

// What listen says when another server holds the folder: that server serves.
Listen_Held :: "another server holds the folder"

// The folder of the personal server (its socket, its lock), made if it is missing, the account's alone. `name`: the
// program's ("ardoise").
runtime_dir :: proc(name: string, allocator := context.allocator) -> string {
	if dir := os.get_env(RUNTIME_ENV, context.temp_allocator); dir != "" { return strings.clone(dir, allocator) }
	return platform_runtime_dir(name, allocator)
}

// A Link over this process's standard input and output: what `ssh host ardoise server --stdio` speaks.
stdio_link :: proc() -> ^Link { return platform_stdio_link() }
