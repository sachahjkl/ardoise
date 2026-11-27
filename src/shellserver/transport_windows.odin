#+build windows
package shellserver

// Windows: a named pipe per account (\\.\pipe\<name>-<folder's hash>), made with a security descriptor that lets the
// account's owner alone open it, and remote clients refused. The "folder" is the server's state folder, which names
// the pipe: two folders, two servers (a test's beside the person's).

import "base:runtime"
import "core:fmt"
import "core:hash"
import "core:os"
import "core:strings"
import "core:sync"
import win "core:sys/windows"

foreign import advapi32 "system:Advapi32.lib"
foreign import kernel32 "system:Kernel32.lib"

@(private = "file", default_calling_convention = "system")
foreign advapi32 {
	ConvertStringSecurityDescriptorToSecurityDescriptorW :: proc(sddl: win.wstring, revision: win.DWORD, sd: ^rawptr, size: ^win.ULONG) -> win.BOOL ---
}
@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	CancelIoEx :: proc(file: win.HANDLE, overlapped: rawptr) -> win.BOOL ---
	CancelSynchronousIo :: proc(thread: win.HANDLE) -> win.BOOL ---
}

@(private = "file")
Handle_Link :: struct { using link: Link, in_, out: win.HANDLE, closed: bool }

platform_runtime_dir :: proc(name: string, allocator := context.allocator) -> string {
	base := os.get_env("LOCALAPPDATA", context.temp_allocator)
	dir := strings.concatenate({base, "\\", name}, allocator)
	_ = os.make_directory_all(dir)
	return dir
}

pipe_name :: proc(dir: string) -> string {
	low := strings.to_lower(dir, context.temp_allocator)
	return fmt.tprintf("\\\\.\\pipe\\ardoise-%x", hash.fnv64a(transmute([]u8)low))
}

@(private = "file")
handle_link :: proc(in_, out: win.HANDLE) -> ^Link {
	l := new(Handle_Link, runtime.heap_allocator())
	l.in_, l.out = in_, out
	l.read = proc(l: ^Link, buf: []u8) -> (int, bool) {
		h := (^Handle_Link)(l)
		got: win.DWORD
		if !win.ReadFile(h.in_, raw_data(buf), win.DWORD(len(buf)), &got, nil) { return 0, false }
		return int(got), got > 0
	}
	l.write = proc(l: ^Link, data: []u8) -> bool {
		h := (^Handle_Link)(l)
		rest := data
		for len(rest) > 0 {
			put: win.DWORD
			if !win.WriteFile(h.out, raw_data(rest), win.DWORD(min(len(rest), 1 << 20)), &put, nil) { return false }
			rest = rest[put:]
		}
		return true
	}
	l.close = proc(l: ^Link) {
		h := (^Handle_Link)(l)
		if sync.atomic_exchange(&h.closed, true) { return }
		CancelIoEx(h.in_, nil)
		win.DisconnectNamedPipe(h.in_)
	}
	l.free = proc(l: ^Link) {
		h := (^Handle_Link)(l)
		win.CloseHandle(h.in_)
		if h.out != h.in_ { win.CloseHandle(h.out) }
		free(h, runtime.heap_allocator())
	}
	return l
}

platform_stdio_link :: proc() -> ^Link {
	return handle_link(win.GetStdHandle(win.STD_INPUT_HANDLE), win.GetStdHandle(win.STD_OUTPUT_HANDLE))
}

connect :: proc(dir: string) -> (l: ^Link, ok: bool) {
	name := win.utf8_to_wstring(pipe_name(dir))
	h := win.CreateFileW(name, win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, 0, nil)
	if h == win.INVALID_HANDLE_VALUE { return }
	return handle_link(h, h), true
}

Listener :: struct {
	name:    string,
	sd:      rawptr,
	first:   win.HANDLE,   // the first instance, made by listen: it holds the name, a second server's fails
	waiting: win.HANDLE,   // the instance accept waits on (closed by listen_close)
	closed:  bool,
}

@(private = "file")
pipe_make :: proc(ls: ^Listener, first: bool) -> win.HANDLE {
	sa := win.SECURITY_ATTRIBUTES{nLength = size_of(win.SECURITY_ATTRIBUTES), lpSecurityDescriptor = ls.sd}
	FILE_FLAG_FIRST_PIPE_INSTANCE :: 0x00080000
	mode: win.DWORD = win.PIPE_ACCESS_DUPLEX | (first ? FILE_FLAG_FIRST_PIPE_INSTANCE : 0)
	return win.CreateNamedPipeW(win.utf8_to_wstring(ls.name), mode,
		win.PIPE_TYPE_BYTE | win.PIPE_READMODE_BYTE | win.PIPE_WAIT | win.PIPE_REJECT_REMOTE_CLIENTS,
		255 /* PIPE_UNLIMITED_INSTANCES */, 1 << 20, 1 << 20, 0, &sa)
}

listen :: proc(dir: string) -> (ls: Listener, why: string) {
	ls.name = strings.clone(pipe_name(dir))
	// (owner rights only: the account that runs the server, no one else, not even to read)
	if !ConvertStringSecurityDescriptorToSecurityDescriptorW(win.utf8_to_wstring("D:P(A;;GA;;;OW)"), 1, &ls.sd, nil) { return {}, "no security descriptor" }
	ls.first = pipe_make(&ls, true)
	// (FILE_FLAG_FIRST_PIPE_INSTANCE: the name taken means another server holds it)
	if ls.first == win.INVALID_HANDLE_VALUE { return {}, Listen_Held }
	return ls, ""
}

accept :: proc(ls: ^Listener) -> (l: ^Link, ok: bool) {
	for !sync.atomic_load(&ls.closed) {
		h := ls.first
		ls.first = nil
		if h == nil { h = pipe_make(ls, false) }
		if h == win.INVALID_HANDLE_VALUE { return }
		ls.waiting = h
		connected := win.ConnectNamedPipe(h, nil) || win.GetLastError() == win.ERROR_PIPE_CONNECTED
		ls.waiting = nil
		if sync.atomic_load(&ls.closed) { win.CloseHandle(h); return }
		if !connected { win.CloseHandle(h); continue }
		return handle_link(h, h), true
	}
	return
}

listen_close :: proc(ls: ^Listener) {
	sync.atomic_store(&ls.closed, true)
	// (a connection of our own ends the accept that waits)
	if l, ok := connect_name(ls.name); ok { link_destroy(l) }
	if ls.first != nil { win.CloseHandle(ls.first) }
	delete(ls.name)
}

@(private = "file")
connect_name :: proc(name: string) -> (l: ^Link, ok: bool) {
	h := win.CreateFileW(win.utf8_to_wstring(name), win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, 0, nil)
	if h == win.INVALID_HANDLE_VALUE { return }
	return handle_link(h, h), true
}

// (a process without a console has no session to leave)
detach_session :: proc() {}

make_private_dir :: proc(dir: string) { _ = os.make_directory_all(dir) }
