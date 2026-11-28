#+build windows
package rex

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import win "core:sys/windows"

foreign import kernel32 "system:Kernel32.lib"
@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	CancelIoEx :: proc(file: win.HANDLE, overlapped: rawptr) -> win.BOOL ---
}

@(private = "file")
Pipe_Transport :: struct {
	using tr: Transport,
	h:        win.HANDLE,
	read_ev:  win.HANDLE,
	write_ev: win.HANDLE,
	closed:   bool,
}

@(private = "file")
pipe_transport :: proc(h: win.HANDLE) -> ^Transport {
	t := new(Pipe_Transport, runtime.heap_allocator())
	t.h = h
	t.read_ev = win.CreateEventW(nil, true, false, nil)
	t.write_ev = win.CreateEventW(nil, true, false, nil)
	t.read = proc(tr: ^Transport, buf: []u8) -> (int, bool) {
		p := (^Pipe_Transport)(tr)
		if sync.atomic_load(&p.closed) { return 0, false }
		got: win.DWORD
		ov := win.OVERLAPPED{hEvent = p.read_ev}
		if !win.ReadFile(p.h, raw_data(buf), win.DWORD(len(buf)), &got, &ov) {
			if win.GetLastError() != win.ERROR_IO_PENDING { return 0, false }
			if !win.GetOverlappedResult(p.h, &ov, &got, true) { return 0, false }
		}
		return int(got), got > 0
	}
	t.write = proc(tr: ^Transport, data: []u8) -> bool {
		p := (^Pipe_Transport)(tr)
		rest := data
		for len(rest) > 0 {
			if sync.atomic_load(&p.closed) { return false }
			put: win.DWORD
			ov := win.OVERLAPPED{hEvent = p.write_ev}
			if !win.WriteFile(p.h, raw_data(rest), win.DWORD(min(len(rest), 1 << 20)), &put, &ov) {
				if win.GetLastError() != win.ERROR_IO_PENDING { return false }
				if !win.GetOverlappedResult(p.h, &ov, &put, true) { return false }
			}
			if put == 0 { return false }
			rest = rest[put:]
		}
		return true
	}
	t.close = proc(tr: ^Transport) {
		p := (^Pipe_Transport)(tr)
		if sync.atomic_exchange(&p.closed, true) { return }
		CancelIoEx(p.h, nil)
	}
	t.free = proc(tr: ^Transport) {
		p := (^Pipe_Transport)(tr)
		if p.read_ev != nil { win.CloseHandle(p.read_ev) }
		if p.write_ev != nil { win.CloseHandle(p.write_ev) }
		win.CloseHandle(p.h)
		free(p, runtime.heap_allocator())
	}
	return t
}

resolve_local_socket :: proc(explicit := "", allocator := context.temp_allocator) -> (path: string, personal: bool) {
	raw := explicit != "" ? explicit : os.get_env("REX_SERVER", context.temp_allocator)
	if raw != "" { return strings.clone(raw, allocator), false }
	return strings.clone(`\\.\pipe\rex`, allocator), true
}

dial_endpoint :: proc(endpoint := "", autostart := true) -> (tr: ^Transport, why: string) {
	path, _ := resolve_local_socket(endpoint, context.temp_allocator)
	h := win.CreateFileW(win.utf8_to_wstring(path), win.GENERIC_READ | win.GENERIC_WRITE, 0, nil, win.OPEN_EXISTING, win.FILE_FLAG_OVERLAPPED, nil)
	if h == win.INVALID_HANDLE_VALUE {
		return nil, fmt.tprintf("cannot reach Rex server at %s", path)
	}
	return pipe_transport(h), ""
}
