#+build linux
package pty

import "base:runtime"
import "core:c"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"

foreign import libc "system:c"

// (glibc's opaque structs, larger than they are: posix_spawn_file_actions_t is 80 bytes, posix_spawnattr_t 336)
@(private = "file") Spawn_Actions :: struct #align(16) { _: [256]u8 }
@(private = "file") Spawn_Attr    :: struct #align(16) { _: [512]u8 }
@(private = "file") POSIX_SPAWN_SETSIGDEF  :: 0x04
@(private = "file") POSIX_SPAWN_SETSIGMASK :: 0x08
@(private = "file") POSIX_SPAWN_SETSID     :: 0x80

@(private = "file", default_calling_convention = "c")
foreign libc {
	posix_spawn_file_actions_init     :: proc(a: ^Spawn_Actions) -> c.int ---
	posix_spawn_file_actions_destroy  :: proc(a: ^Spawn_Actions) -> c.int ---
	posix_spawn_file_actions_addopen  :: proc(a: ^Spawn_Actions, fd: c.int, path: cstring, oflag: c.int, mode: c.uint) -> c.int ---
	posix_spawn_file_actions_adddup2  :: proc(a: ^Spawn_Actions, fd, newfd: c.int) -> c.int ---
	posix_spawn_file_actions_addchdir_np :: proc(a: ^Spawn_Actions, path: cstring) -> c.int ---
	posix_spawnattr_init              :: proc(a: ^Spawn_Attr) -> c.int ---
	posix_spawnattr_destroy           :: proc(a: ^Spawn_Attr) -> c.int ---
	posix_spawnattr_setflags          :: proc(a: ^Spawn_Attr, flags: c.short) -> c.int ---
	posix_spawnattr_setsigmask        :: proc(a: ^Spawn_Attr, mask: ^posix.sigset_t) -> c.int ---
	posix_spawnattr_setsigdefault     :: proc(a: ^Spawn_Attr, mask: ^posix.sigset_t) -> c.int ---
	posix_spawn :: proc(pid: ^posix.pid_t, path: cstring, actions: ^Spawn_Actions, attr: ^Spawn_Attr, argv: [^]cstring, envp: [^]cstring) -> c.int ---
	ioctl       :: proc(fd: c.int, request: c.ulong, #c_vararg args: ..any) -> c.int ---
	tcgetpgrp   :: proc(fd: c.int) -> posix.pid_t ---
	ptsname_r   :: proc(fd: c.int, buf: [^]u8, len: c.size_t) -> c.int ---
}

@(private = "file") TIOCSWINSZ :: 0x5414
@(private = "file") Winsize :: struct { rows, cols, x_pixels, y_pixels: u16 }

Pty :: struct {
	master: c.int,
	wake:   [2]c.int,   // read's poll wakes on wake[0] (interrupt writes wake[1])
	pid:    int,
	ended:  bool,       // (atomic) interrupt or the program's end: read says false from now on
	exit:   Exit,
	waited: bool,
}

// Starts `o.command` in a new pseudo-terminal. The terminal's end is close-on-exec: no other child inherits it.
start :: proc(o: Options, allocator := context.allocator) -> (p: ^Pty, err: Error) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	master := posix.posix_openpt({.RDWR, .NOCTTY, .CLOEXEC})
	if master < 0 { return nil, .No_Terminal }
	ok := false
	defer if !ok { posix.close(master) }
	if posix.grantpt(master) != .OK || posix.unlockpt(master) != .OK { return nil, .No_Terminal }
	// (ptsname_r: ptsname's buffer is shared, and two starts at once would each open the other's terminal)
	name_buf: [128]u8
	if ptsname_r(c.int(master), &name_buf[0], len(name_buf)) != 0 { return nil, .No_Terminal }
	slave_path := cstring(&name_buf[0])
	cols, rows := o.cols != 0 ? o.cols : DEFAULT_COLS, o.rows != 0 ? o.rows : DEFAULT_ROWS
	ws := Winsize{rows = rows, cols = cols, x_pixels = cols * o.cell_w, y_pixels = rows * o.cell_h}
	ioctl(c.int(master), TIOCSWINSZ, &ws)

	command := o.command
	if len(command) == 0 { command = {default_shell(context.temp_allocator)} }
	argv := make([]cstring, len(command) + 1, context.temp_allocator)
	for a, i in command { argv[i] = strings.clone_to_cstring(a, context.temp_allocator) }
	if o.login && len(o.command) == 0 {
		base := command[0][strings.last_index_byte(command[0], '/') + 1:]
		argv[0] = strings.clone_to_cstring(strings.concatenate({"-", base}, context.temp_allocator), context.temp_allocator)
	}
	// (libc's environ is not declared here: a foreign variable gets a mangled name in an optimised build)
	env := o.env != nil ? o.env : environment_now(context.temp_allocator)
	e := make([dynamic]cstring, 0, len(env) + 1, context.temp_allocator)
	for kv in env {
		// Odin dev-2026-11a's os.environ appends a trailing "" on Linux; empty envp entries crash strict children (e.g. Zig).
		if len(kv) == 0 { continue }
		append(&e, strings.clone_to_cstring(kv, context.temp_allocator))
	}
	append(&e, nil)
	envp := raw_data(e)
	path, found := find_program(command[0], o.env)
	if !found { return nil, .Not_Started }

	// The child: a new session (glibc applies setsid before the file actions), whose first open of the terminal makes
	// it the controlling one; the three standard ends on it; the signals as a fresh process has them.
	actions: Spawn_Actions
	attr: Spawn_Attr
	posix_spawn_file_actions_init(&actions)
	defer posix_spawn_file_actions_destroy(&actions)
	posix_spawnattr_init(&attr)
	defer posix_spawnattr_destroy(&attr)
	posix_spawn_file_actions_addopen(&actions, 0, slave_path, 2 /* O_RDWR */, 0)
	posix_spawn_file_actions_adddup2(&actions, 0, 1)
	posix_spawn_file_actions_adddup2(&actions, 0, 2)
	if o.dir != "" { posix_spawn_file_actions_addchdir_np(&actions, strings.clone_to_cstring(o.dir, context.temp_allocator)) }
	empty, all: posix.sigset_t
	posix.sigemptyset(&empty)
	posix.sigfillset(&all)
	posix_spawnattr_setsigmask(&attr, &empty)
	posix_spawnattr_setsigdefault(&attr, &all)
	posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSID | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF)
	pid: posix.pid_t
	if posix_spawn(&pid, strings.clone_to_cstring(path, context.temp_allocator), &actions, &attr, raw_data(argv), envp) != 0 {
		return nil, .Not_Started
	}
	p = new(Pty, allocator)
	p.master, p.pid = c.int(master), int(pid)
	fds: [2]linux.Fd
	if linux.pipe2(&fds, {.CLOEXEC, .NONBLOCK}) == .NONE { p.wake = {c.int(fds[0]), c.int(fds[1])} } else { p.wake = {-1, -1} }
	ok = true
	return p, .None
}

// What the program wrote, at most len(buf) bytes. False: it ended (or interrupt was called); nothing more comes.
read :: proc(p: ^Pty, buf: []u8) -> (n: int, ok: bool) {
	for !sync.atomic_load(&p.ended) {
		fds := [2]linux.Poll_Fd{{fd = linux.Fd(p.master), events = {.IN}}, {fd = linux.Fd(p.wake[0]), events = {.IN}}}
		count := p.wake[0] >= 0 ? 2 : 1
		_, perr := linux.poll(fds[:count], -1)
		if perr == .EINTR { continue }
		if count == 2 && fds[1].revents != {} { break }
		got, rerr := linux.read(linux.Fd(p.master), buf)
		if rerr == .EINTR || rerr == .EAGAIN { continue }
		if rerr != .NONE || got == 0 { break }   // (EIO: every end of the program's side is closed)
		return got, true
	}
	sync.atomic_store(&p.ended, true)
	return 0, false
}

// All of `data` to the program. False: it ended.
write :: proc(p: ^Pty, data: []u8) -> bool {
	rest := data
	for len(rest) > 0 {
		n, err := linux.write(linux.Fd(p.master), rest)
		if err == .EINTR || err == .EAGAIN { continue }
		if err != .NONE { return false }
		rest = rest[n:]
	}
	return true
}

// The terminal's size: the program gets SIGWINCH.
resize :: proc(p: ^Pty, cols, rows: u16, cell_w: u16 = 0, cell_h: u16 = 0) -> bool {
	ws := Winsize{rows = rows, cols = cols, x_pixels = cols * cell_w, y_pixels = rows * cell_h}
	return ioctl(p.master, TIOCSWINSZ, &ws) == 0
}

// The reader's read returns false at once (another thread asks the end).
interrupt :: proc(p: ^Pty) {
	sync.atomic_store(&p.ended, true)
	if p.wake[1] >= 0 {
		one := [1]u8{1}
		_, _ = linux.write(linux.Fd(p.wake[1]), one[:])
	}
}

// The program and its children are asked to end: SIGHUP to its session, as a terminal closed does.
hangup :: proc(p: ^Pty) {
	if p.pid > 0 && !p.waited { linux.kill(linux.Pid(-p.pid), .SIGHUP) }
}

@(private = "file")
exit_of :: proc(status: u32) -> Exit {
	sig := int(status & 0x7f)
	return sig == 0 ? Exit{code = int((status >> 8) & 0xff)} : Exit{code = 128 + sig, signal = sig}
}

// The program's end; waits for it. (After read said false: it has ended or is ending.)
wait :: proc(p: ^Pty) -> Exit {
	if p.waited { return p.exit }
	status: u32
	for {
		_, err := linux.waitpid(linux.Pid(p.pid), &status, {}, nil)
		if err == .EINTR { continue }
		break
	}
	p.waited, p.exit = true, exit_of(status)
	return p.exit
}

// Whether the program has ended, without waiting; its end if so.
exited :: proc(p: ^Pty) -> (e: Exit, done: bool) {
	if p.waited { return p.exit, true }
	status: u32
	got, err := linux.waitpid(linux.Pid(p.pid), &status, {.WNOHANG}, nil)
	if err != .NONE || got == 0 { return }
	p.waited, p.exit = true, exit_of(status)
	return p.exit, true
}

// Frees the terminal. A program that still runs is hung up first.
destroy :: proc(p: ^Pty) {
	if p == nil { return }
	if !p.waited {
		hangup(p)
		_, _ = exited(p)
	}
	posix.close(posix.FD(p.master))
	if p.wake[0] >= 0 { posix.close(posix.FD(p.wake[0])); posix.close(posix.FD(p.wake[1])) }
	free(p)
}

process_id :: proc(p: ^Pty) -> int { return p.pid }

// What runs in the foreground now: the terminal's foreground process group, its leader's name and folder (/proc).
foreground :: proc(p: ^Pty, allocator := context.allocator) -> (f: Foreground, ok: bool) {
	pgid := int(tcgetpgrp(p.master))
	if pgid <= 0 { return }
	f.pid = pgid
	comm, err := os.read_entire_file(proc_path(pgid, "comm"), context.temp_allocator)
	if err != nil { return }
	f.name = strings.clone(strings.trim_space(string(comm)), allocator)
	if dir, derr := os.read_link(proc_path(pgid, "cwd"), context.temp_allocator); derr == nil { f.dir = strings.clone(dir, allocator) }
	return f, true
}

// The folder the shell itself is in now: what a new pane beside it starts in.
shell_dir :: proc(p: ^Pty, allocator := context.allocator) -> string {
	dir, err := os.read_link(proc_path(p.pid, "cwd"), context.temp_allocator)
	return err == nil ? strings.clone(dir, allocator) : ""
}

// The person's shell: $SHELL, else their account's, else /bin/sh.
default_shell :: proc(allocator := context.allocator) -> string {
	if s := os.get_env("SHELL", context.temp_allocator); s != "" { return strings.clone(s, allocator) }
	if pw := posix.getpwuid(posix.getuid()); pw != nil && pw.pw_shell != nil { return strings.clone(string(pw.pw_shell), allocator) }
	return strings.clone("/bin/sh", allocator)
}

// This process's environment, "NAME=value".
environment_now :: proc(allocator := context.allocator) -> []string {
	env, _ := os.environ(allocator)
	// Drop empty entries from Odin dev-2026-11a's os.environ off-by-one bug on Linux.
	n := 0
	for kv in env {
		if len(kv) == 0 { continue }
		env[n] = kv
		n += 1
	}
	return env[:n]
}

@(private = "file")
proc_path :: proc(pid: int, what: string) -> string {
	buf: [24]u8
	return strings.concatenate({"/proc/", strconv.write_int(buf[:], i64(pid), 10), "/", what}, context.temp_allocator)
}

// A program's file: a path as it is, a bare name in the absolute folders of PATH (of `env` when it says one).
@(private = "file")
find_program :: proc(name: string, env: []string) -> (path: string, ok: bool) {
	if strings.contains_rune(name, '/') { return name, true }
	search := os.get_env("PATH", context.temp_allocator)
	for kv in env { if strings.has_prefix(kv, "PATH=") { search = kv[5:] } }
	for dir in strings.split(search, ":", context.temp_allocator) {
		if !strings.has_prefix(dir, "/") { continue }
		candidate := strings.concatenate({dir, "/", name}, context.temp_allocator)
		if posix.access(strings.clone_to_cstring(candidate, context.temp_allocator), {.X_OK}) == .OK { return candidate, true }
	}
	return
}
