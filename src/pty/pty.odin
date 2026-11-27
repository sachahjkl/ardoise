// gt:pty (in ardoise until it moves to the toolkit): a pseudo-terminal and the program in it. Linux: posix_openpt and
// posix_spawn with a new session, whose first open of the terminal makes it the controlling one (no fork in a process
// that has threads). Windows: the system's ConPTY (CreatePseudoConsole), nothing shipped beside the program. Other
// systems: start says .Unsupported, until a backend plugs in (pty_other.odin).
//
// Every call waits on the system: never on an interface's thread. One thread reads (read), any thread writes (write is
// whole or false), resizes, interrupts. The reader owns the end: after read says false, it calls wait for the exit code,
// then destroy. The intent: src/md/infrastructure/pty.md.
package pty

import "core:strings"

Error :: enum u8 {
	None,
	Unsupported,      // no backend on this system
	No_Terminal,      // the system gave no pseudo-terminal
	Not_Started,      // the program did not start (not found, not allowed)
}

Options :: struct {
	command:  []string,   // the program and its arguments (empty: the person's shell, default_shell)
	dir:      string,     // its working folder ("": this process's)
	env:      []string,   // its whole environment, "NAME=value" (nil: this process's)
	cols, rows: u16,      // the grid (0: 80 × 24)
	cell_w, cell_h: u16,  // a cell in pixels, for the programs that ask (0: unknown)
	login:    bool,       // Linux: the default shell as a login shell (its argv[0] starts with "-")
}

// The program's end, as wait gives it.
Exit :: struct {
	code:   int,    // its exit code (a signal: 128 + the signal, as shells say it)
	signal: int,    // the signal that ended it (0: none)
}

// What runs in the terminal now: the foreground program (Linux: the terminal's foreground process group; Windows: the
// deepest process under the shell). Its name ("vim"), its process, its folder when the system tells.
Foreground :: struct {
	pid:  int,
	name: string,
	dir:  string,
}

DEFAULT_COLS :: 80
DEFAULT_ROWS :: 24

// The environment of a terminal's program: `base` (nil: this process's) with what a terminal says of itself (its kind,
// true colours, its name and version as TERM_PROGRAM), then `extra`, which replaces what it names.
environment :: proc(base: []string, term_program, version: string, extra: []string = nil, allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	ours := [?]string{"TERM=xterm-256color", "COLORTERM=truecolor", strings.concatenate({"TERM_PROGRAM=", term_program}, allocator), strings.concatenate({"TERM_PROGRAM_VERSION=", version}, allocator)}
	src := base
	if src == nil { src = environment_now(context.temp_allocator) }
	for kv in src {
		if env_names(env_name(kv), ours[:]) || env_names(env_name(kv), extra) { continue }
		append(&out, strings.clone(kv, allocator))
	}
	for kv in ours {
		if env_names(env_name(kv), extra) { continue }
		append(&out, kv)
	}
	for kv in extra { append(&out, strings.clone(kv, allocator)) }
	return out[:]
}

@(private = "file")
env_name :: proc(kv: string) -> string {
	eq := strings.index_byte(kv, '=')
	return eq < 0 ? kv : kv[:eq]
}

@(private = "file")
env_names :: proc(name: string, set: []string) -> bool {
	for kv in set { if env_name(kv) == name { return true } }
	return false
}
