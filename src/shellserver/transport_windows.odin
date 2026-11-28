#+build windows
package shellserver

// Windows: a named pipe per account (\\.\pipe\<name>-<folder's hash>), made with a security descriptor that lets the
// account's owner alone open it, and remote clients refused. The "folder" is the server's state folder, which names
// the pipe: two folders, two servers (a test's beside the person's).
//
// Duplex named pipes MUST use FILE_FLAG_OVERLAPPED: a synchronous Windows handle serialises ReadFile and WriteFile
// across threads, so a reader thread blocked in ReadFile deadlocks any concurrent WriteFile on the same handle.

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
	ConvertSidToStringSidW :: proc(sid: win.PSID, str: ^win.LPWSTR) -> win.BOOL ---
}

// SDDL granting full access only to the current process's user account (and SYSTEM): unlike OW (OWNER_RIGHTS), an
// explicit user SID allows CreateFileW from the same user including elevated administrator tokens.
@(private = "file")
owner_sddl :: proc(allocator := context.temp_allocator) -> (sddl: string, why: string) {
	tok: win.HANDLE
	if !win.OpenProcessToken(win.GetCurrentProcess(), win.TOKEN_QUERY, &tok) {
		return "", fmt.tprintf("OpenProcessToken failed (%d)", win.GetLastError())
	}
	defer win.CloseHandle(tok)
	need: win.DWORD
	_ = win.GetTokenInformation(tok, .TokenUser, nil, 0, &need)
	if need == 0 {
		return "", fmt.tprintf("GetTokenInformation size failed (%d)", win.GetLastError())
	}
	// (8-byte aligned: GetTokenInformation requires pointer alignment for TOKEN_USER)
	buf := make([]u64, (int(need) + 7) / 8, context.temp_allocator)
	if !win.GetTokenInformation(tok, .TokenUser, raw_data(buf), need, &need) {
		return "", fmt.tprintf("GetTokenInformation failed (%d)", win.GetLastError())
	}
	tu := (^win.TOKEN_USER)(raw_data(buf))
	sid_w: win.LPWSTR
	if !ConvertSidToStringSidW(tu.User.Sid, &sid_w) || sid_w == nil {
		return "", fmt.tprintf("ConvertSidToStringSidW failed (%d)", win.GetLastError())
	}
	defer win.LocalFree(sid_w)
	sid, err := win.wstring_to_utf8_alloc(win.wstring(sid_w), -1, context.temp_allocator)
	if err != nil || sid == "" {
		return "", fmt.tprintf("sid utf8 failed (%v)", err)
	}
	return fmt.aprintf("D:P(A;;GA;;;%s)", sid, allocator = allocator), ""
}
@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	CancelIoEx :: proc(file: win.HANDLE, overlapped: rawptr) -> win.BOOL ---
}

@(private = "file")
Handle_Link :: struct {
	using link: Link,
	in_, out:   win.HANDLE,
	read_ev:    win.HANDLE,
	write_ev:   win.HANDLE,
	overlapped: bool,
	server:     bool,
	closed:     bool,
}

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
handle_link :: proc(in_, out: win.HANDLE, overlapped, server: bool) -> ^Link {
	l := new(Handle_Link, runtime.heap_allocator())
	l.in_, l.out, l.overlapped, l.server = in_, out, overlapped, server
	if overlapped {
		l.read_ev = win.CreateEventW(nil, true, false, nil)
		l.write_ev = win.CreateEventW(nil, true, false, nil)
	}
	l.read = proc(l: ^Link, buf: []u8) -> (int, bool) {
		h := (^Handle_Link)(l)
		if sync.atomic_load(&h.closed) { return 0, false }
		got: win.DWORD
		if !h.overlapped {
			if !win.ReadFile(h.in_, raw_data(buf), win.DWORD(len(buf)), &got, nil) { return 0, false }
			return int(got), got > 0
		}
		ov := win.OVERLAPPED{hEvent = h.read_ev}
		if !win.ReadFile(h.in_, raw_data(buf), win.DWORD(len(buf)), &got, &ov) {
			if win.GetLastError() != win.ERROR_IO_PENDING { return 0, false }
			if !win.GetOverlappedResult(h.in_, &ov, &got, true) { return 0, false }
		}
		return int(got), got > 0
	}
	l.write = proc(l: ^Link, data: []u8) -> bool {
		h := (^Handle_Link)(l)
		rest := data
		for len(rest) > 0 {
			if sync.atomic_load(&h.closed) { return false }
			n := win.DWORD(min(len(rest), 1 << 20))
			put: win.DWORD
			if !h.overlapped {
				if !win.WriteFile(h.out, raw_data(rest), n, &put, nil) { return false }
			} else {
				ov := win.OVERLAPPED{hEvent = h.write_ev}
				if !win.WriteFile(h.out, raw_data(rest), n, &put, &ov) {
					if win.GetLastError() != win.ERROR_IO_PENDING { return false }
					if !win.GetOverlappedResult(h.out, &ov, &put, true) { return false }
				}
			}
			if put == 0 { return false }
			rest = rest[put:]
		}
		return true
	}
	l.close = proc(l: ^Link) {
		h := (^Handle_Link)(l)
		if sync.atomic_exchange(&h.closed, true) { return }
		CancelIoEx(h.in_, nil)
		if h.out != h.in_ { CancelIoEx(h.out, nil) }
		if h.server { win.DisconnectNamedPipe(h.in_) }
	}
	l.free = proc(l: ^Link) {
		h := (^Handle_Link)(l)
		if h.read_ev != nil { win.CloseHandle(h.read_ev) }
		if h.write_ev != nil { win.CloseHandle(h.write_ev) }
		win.CloseHandle(h.in_)
		if h.out != h.in_ { win.CloseHandle(h.out) }
		free(h, runtime.heap_allocator())
	}
	return l
}

platform_stdio_link :: proc() -> ^Link {
	return handle_link(win.GetStdHandle(win.STD_INPUT_HANDLE), win.GetStdHandle(win.STD_OUTPUT_HANDLE), false, false)
}

connect :: proc(dir: string) -> (l: ^Link, ok: bool) {
	name := win.utf8_to_wstring(pipe_name(dir))
	h := win.CreateFileW(name, win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, win.FILE_FLAG_OVERLAPPED, nil)
	if h == win.INVALID_HANDLE_VALUE { return }
	return handle_link(h, h, true, false), true
}

Listener :: struct {
	name:      string,
	sd:        rawptr,
	first:     win.HANDLE,   // the first instance, made by listen: it holds the name, a second server's fails
	accept_ev: win.HANDLE,   // event for overlapped ConnectNamedPipe
	waiting:   win.HANDLE,   // the instance accept waits on (cancelled by listen_close)
	lock:      sync.Mutex,   // guards waiting against listen_close
	closed:    bool,
}

@(private = "file")
pipe_make :: proc(ls: ^Listener, first: bool) -> win.HANDLE {
	sa := win.SECURITY_ATTRIBUTES{nLength = size_of(win.SECURITY_ATTRIBUTES), lpSecurityDescriptor = ls.sd}
	FILE_FLAG_FIRST_PIPE_INSTANCE :: 0x00080000
	mode: win.DWORD = win.PIPE_ACCESS_DUPLEX | win.FILE_FLAG_OVERLAPPED | (first ? FILE_FLAG_FIRST_PIPE_INSTANCE : 0)
	return win.CreateNamedPipeW(win.utf8_to_wstring(ls.name), mode,
		win.PIPE_TYPE_BYTE | win.PIPE_READMODE_BYTE | win.PIPE_WAIT | win.PIPE_REJECT_REMOTE_CLIENTS,
		255 /* PIPE_UNLIMITED_INSTANCES */, 1 << 20, 1 << 20, 0, &sa)
}

listen :: proc(dir: string) -> (ls: Listener, why: string) {
	ls.name = strings.clone(pipe_name(dir))
	// (current user's SID only: the account that runs the server, no one else, not even to read)
	sddl, sid_why := owner_sddl()
	if sid_why != "" { return {}, fmt.tprintf("no security descriptor: %s", sid_why) }
	if !ConvertStringSecurityDescriptorToSecurityDescriptorW(win.utf8_to_wstring(sddl), 1, &ls.sd, nil) {
		return {}, fmt.tprintf("no security descriptor: ConvertSD(%q) failed (%d)", sddl, win.GetLastError())
	}
	ls.accept_ev = win.CreateEventW(nil, true, false, nil)
	ls.first = pipe_make(&ls, true)
	// (FILE_FLAG_FIRST_PIPE_INSTANCE: the name taken means another server holds it)
	if ls.first == win.INVALID_HANDLE_VALUE {
		if ls.accept_ev != nil { win.CloseHandle(ls.accept_ev) }
		return {}, Listen_Held
	}
	return ls, ""
}

accept :: proc(ls: ^Listener) -> (l: ^Link, ok: bool) {
	for !sync.atomic_load(&ls.closed) {
		h := ls.first
		ls.first = nil
		if h == nil { h = pipe_make(ls, false) }
		if h == win.INVALID_HANDLE_VALUE { return }
		sync.lock(&ls.lock)
		if sync.atomic_load(&ls.closed) {
			sync.unlock(&ls.lock)
			win.CloseHandle(h)
			return
		}
		ls.waiting = h
		sync.unlock(&ls.lock)
		ov := win.OVERLAPPED{hEvent = ls.accept_ev}
		connected := bool(win.ConnectNamedPipe(h, &ov))
		if !connected {
			err := win.GetLastError()
			if err == win.ERROR_PIPE_CONNECTED {
				connected = true
			} else if err == win.ERROR_IO_PENDING {
				dummy: win.DWORD
				connected = bool(win.GetOverlappedResult(h, &ov, &dummy, true))
			}
		}
		sync.lock(&ls.lock)
		ls.waiting = nil
		sync.unlock(&ls.lock)
		if sync.atomic_load(&ls.closed) { win.CloseHandle(h); return }
		if !connected { win.CloseHandle(h); continue }
		return handle_link(h, h, true, true), true
	}
	return
}

listen_close :: proc(ls: ^Listener) {
	sync.atomic_store(&ls.closed, true)
	sync.lock(&ls.lock)
	w := ls.waiting
	sync.unlock(&ls.lock)
	if w != nil { CancelIoEx(w, nil) }
	// (fallback poke in case accept entered ConnectNamedPipe just before CancelIoEx)
	if l, ok := connect_name(ls.name); ok { link_destroy(l) }
	if ls.first != nil { win.CloseHandle(ls.first) }
	if ls.accept_ev != nil { win.CloseHandle(ls.accept_ev) }
	delete(ls.name)
}

@(private = "file")
connect_name :: proc(name: string) -> (l: ^Link, ok: bool) {
	h := win.CreateFileW(win.utf8_to_wstring(name), win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, win.FILE_FLAG_OVERLAPPED, nil)
	if h == win.INVALID_HANDLE_VALUE { return }
	return handle_link(h, h, true, false), true
}

// (a process without a console has no session to leave)
detach_session :: proc() {}

make_private_dir :: proc(dir: string) { _ = os.make_directory_all(dir) }
