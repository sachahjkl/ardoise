#+build linux
package shellserver

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sys/linux"
import "core:sys/posix"

SOCKET_NAME :: "server.sock"
LOCK_NAME   :: "server.lock"

@(private = "file")
Fd_Link :: struct { using link: Link, fd: linux.Fd, out: linux.Fd }

platform_runtime_dir :: proc(name: string, allocator := context.allocator) -> string {
	base := os.get_env("XDG_RUNTIME_DIR", context.temp_allocator)
	if base == "" { base = fmt.tprintf("/tmp/%s-%d", name, posix.getuid()) }
	dir := strings.concatenate({base, "/", name}, allocator)
	make_private_dir(dir)
	return dir
}

// (0700: another account cannot even list it)
make_private_dir :: proc(dir: string) {
	cdir := strings.clone_to_cstring(dir, context.temp_allocator)
	posix.mkdir(cdir, {.IRUSR, .IWUSR, .IXUSR})
	posix.chmod(cdir, {.IRUSR, .IWUSR, .IXUSR})
}

@(private = "file")
fd_link :: proc(fd: linux.Fd, out: linux.Fd = -1) -> ^Link {
	l := new(Fd_Link, runtime.heap_allocator())   // (links are freed by whichever thread ends them)
	l.fd, l.out = fd, out >= 0 ? out : fd
	l.read = proc(l: ^Link, buf: []u8) -> (int, bool) {
		f := (^Fd_Link)(l)
		for {
			n, err := linux.read(f.fd, buf)
			if err == .EINTR { continue }
			return n, err == .NONE && n > 0
		}
	}
	l.write = proc(l: ^Link, data: []u8) -> bool {
		f := (^Fd_Link)(l)
		rest := data
		for len(rest) > 0 {
			n, err := linux.send(f.out, rest, {.NOSIGNAL})
			if err == .ENOTSOCK { n, err = linux.write(f.out, rest) }
			if err == .EINTR || err == .EAGAIN { continue }
			if err != .NONE { return false }
			rest = rest[n:]
		}
		return true
	}
	l.close = proc(l: ^Link) {
		f := (^Fd_Link)(l)
		linux.shutdown(f.fd, .RDWR)
		if f.out != f.fd { linux.close(f.out); f.out = -1 }
	}
	l.free = proc(l: ^Link) {
		f := (^Fd_Link)(l)
		linux.close(f.fd)
		if f.out >= 0 && f.out != f.fd { linux.close(f.out) }
		free(f, runtime.heap_allocator())
	}
	return l
}

platform_stdio_link :: proc() -> ^Link { return fd_link(0, 1) }

@(private = "file")
address_of :: proc(dir: string) -> (a: linux.Sock_Addr_Un, ok: bool) {
	path := strings.concatenate({dir, "/", SOCKET_NAME}, context.temp_allocator)
	if len(path) >= len(a.sun_path) { return }
	a.sun_family = .UNIX
	copy(a.sun_path[:], path)
	return a, true
}

// A client's stream to the server of `dir`. False: no server listens there.
connect :: proc(dir: string) -> (l: ^Link, ok: bool) {
	addr := address_of(dir) or_return
	fd, err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, {})
	if err != .NONE { return }
	if linux.connect(fd, &addr) != .NONE { linux.close(fd); return }
	return fd_link(fd), true
}

Listener :: struct {
	fd:   linux.Fd,
	lock: linux.Fd,   // flock'd for the server's life: a second server finds it held
	path: string,
}

// The server's socket in `dir`, once it holds the folder's lock. why: "" listening; Listen_Held when another server
// holds it; else what failed.
listen :: proc(dir: string) -> (ls: Listener, why: string) {
	make_private_dir(dir)
	lock_path := strings.clone_to_cstring(strings.concatenate({dir, "/", LOCK_NAME}, context.temp_allocator), context.temp_allocator)
	lfd, lerr := linux.open(lock_path, {.RDWR, .CREAT, .CLOEXEC}, {.IRUSR, .IWUSR})
	if lerr != .NONE { return {}, fmt.tprintf("%s cannot be opened", lock_path) }
	LOCK_EX :: 2
	LOCK_NB :: 4
	if linux.syscall(linux.SYS_flock, uintptr(lfd), uintptr(LOCK_EX | LOCK_NB)) != 0 { linux.close(lfd); return {}, Listen_Held }
	addr, has := address_of(dir)
	if !has { linux.close(lfd); return {}, fmt.tprintf("%s is too long a folder for a socket (108 bytes at most)", dir) }
	path := strings.concatenate({dir, "/", SOCKET_NAME}, context.temp_allocator)
	posix.unlink(strings.clone_to_cstring(path, context.temp_allocator))   // (a server that died left it: the lock is ours)
	fd, err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, {})
	if err != .NONE { linux.close(lfd); return {}, "no socket" }
	if linux.bind(fd, &addr) != .NONE || linux.listen(fd, 64) != .NONE { linux.close(fd); linux.close(lfd); return {}, fmt.tprintf("%s cannot be listened on", path) }
	posix.chmod(strings.clone_to_cstring(path, context.temp_allocator), {.IRUSR, .IWUSR})
	return {fd = fd, lock = lfd, path = strings.clone(path)}, ""
}

// The next client, once the system says it is this account's. False: the listener was closed.
accept :: proc(ls: ^Listener) -> (l: ^Link, ok: bool) {
	for {
		addr: linux.Sock_Addr_Un
		fd, err := linux.accept(ls.fd, &addr, {.CLOEXEC})
		if err == .EINTR || err == .ECONNABORTED { continue }
		if err != .NONE { return }
		if !peer_is_us(fd) { linux.close(fd); continue }
		return fd_link(fd), true
	}
}

// (the socket's folder is 0700 already; the peer's account is checked too, in case the folder's rights were changed)
@(private = "file")
peer_is_us :: proc(fd: linux.Fd) -> bool {
	Ucred :: struct { pid: i32, uid: u32, gid: u32 }
	cred: Ucred
	size := u32(size_of(Ucred))
	SOL_SOCKET :: 1
	SO_PEERCRED :: 17
	r := linux.syscall(linux.SYS_getsockopt, uintptr(fd), uintptr(SOL_SOCKET), uintptr(SO_PEERCRED), uintptr(&cred), uintptr(&size))
	return r == 0 && cred.uid == u32(posix.getuid())
}

listen_close :: proc(ls: ^Listener) {
	linux.shutdown(ls.fd, .RDWR)
	linux.close(ls.fd)
	posix.unlink(strings.clone_to_cstring(ls.path, context.temp_allocator))
	linux.close(ls.lock)
	delete(ls.path)
}

// This process leaves its parent's session: the terminal it was started from closing does not hang it up.
detach_session :: proc() { posix.setsid() }
