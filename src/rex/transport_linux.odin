#+build linux
package rex

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/linux"
import "core:sys/posix"
import "core:thread"
import "core:time"
import process "gt:process"

@(private = "file")
Fd_Transport :: struct {
	using tr: Transport,
	fd:       posix.FD,
	closed:   bool,
}

@(private = "file")
fd_transport :: proc(fd: posix.FD) -> ^Transport {
	t := new(Fd_Transport, runtime.heap_allocator())
	t.fd = fd
	t.read = proc(tr: ^Transport, buf: []u8) -> (int, bool) {
		f := (^Fd_Transport)(tr)
		for !sync.atomic_load(&f.closed) {
			n := posix.read(f.fd, raw_data(buf), len(buf))
			if n > 0 { return int(n), true }
			if n == 0 { return 0, false }
			if posix.errno() == .EINTR { continue }
			return 0, false
		}
		return 0, false
	}
	t.write = proc(tr: ^Transport, data: []u8) -> bool {
		f := (^Fd_Transport)(tr)
		rest := data
		for len(rest) > 0 {
			if sync.atomic_load(&f.closed) { return false }
			n := posix.write(f.fd, raw_data(rest), len(rest))
			if n > 0 { rest = rest[n:]; continue }
			if n < 0 && posix.errno() == .EINTR { continue }
			return false
		}
		return true
	}
	t.close = proc(tr: ^Transport) {
		f := (^Fd_Transport)(tr)
		if sync.atomic_exchange(&f.closed, true) { return }
		_ = linux.shutdown(linux.Fd(f.fd), .RDWR)
	}
	t.free = proc(tr: ^Transport) {
		f := (^Fd_Transport)(tr)
		posix.close(f.fd)
		free(f, runtime.heap_allocator())
	}
	return t
}

// Connects a stream Unix domain socket at `path`.
@(private)
dial_unix :: proc(path: string) -> (^Transport, bool) {
	if path == "" || len(path) >= 107 { return nil, false }
	fd, err := linux.socket(.UNIX, .STREAM, {.CLOEXEC}, {})
	if err != .NONE { return nil, false }
	addr: linux.Sock_Addr_Un
	addr.sun_family = .UNIX
	copy(addr.sun_path[:], transmute([]u8)path)
	if linux.connect(fd, &addr) != .NONE {
		posix.close(posix.FD(fd))
		return nil, false
	}
	return fd_transport(posix.FD(fd)), true
}

// Resolves the local Rex server Unix socket path: explicit endpoint / $REX_SERVER, else personal
// $XDG_RUNTIME_DIR/rex/server.sock, else shared /run/rex/server.sock.
resolve_local_socket :: proc(explicit := "", allocator := context.temp_allocator) -> (path: string, personal: bool) {
	raw := explicit != "" ? explicit : os.get_env("REX_SERVER", context.temp_allocator)
	if raw != "" {
		p := strings.trim_prefix(raw, "unix://")
		return strings.clone(p, allocator), false
	}
	rt := os.get_env("XDG_RUNTIME_DIR", context.temp_allocator)
	if rt == "" { rt = fmt.tprintf("/run/user/%d", int(posix.getuid())) }
	pers := strings.concatenate({rt, "/rex/server.sock"}, context.temp_allocator)
	if os.exists(pers) { return strings.clone(pers, allocator), true }
	if os.exists("/run/rex/server.sock") { return strings.clone("/run/rex/server.sock", allocator), false }
	return strings.clone(pers, allocator), true
}

// Opens a transport to the local Rex server (auto-starting `rex server start` if needed when autostart is true).
dial_endpoint :: proc(endpoint := "", autostart := true) -> (tr: ^Transport, why: string) {
	path, personal := resolve_local_socket(endpoint, context.temp_allocator)
	if t, ok := dial_unix(path); ok { return t, "" }
	if !autostart || !personal {
		return nil, fmt.tprintf("cannot reach Rex server at %s", path)
	}
	// Start the personal Rex server in the background and poll briefly for its socket.
	p, err := process.start({command = {"rex", "server", "start"}})
	if err != nil {
		return nil, "rex is not installed or could not start (install rex and run 'rex server start')"
	}
	thread.run_with_poly_data(p, proc(p: os.Process) { _, _ = os.process_wait(p) })
	began := time.tick_now()
	for time.tick_since(began) < 5 * time.Second {
		if t, ok := dial_unix(path); ok { return t, "" }
		time.sleep(15 * time.Millisecond)
	}
	return nil, fmt.tprintf("Rex server did not answer at %s", path)
}
