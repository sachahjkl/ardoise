#+build windows
package pty

// The system's ConPTY: a pseudo console between two pipes, the program started on it with the attribute that names it.
// Nothing is shipped beside the program (no OpenConsole, no conpty.dll): what the system's ConPTY passes is what the
// terminal gets. The pseudo console keeps its output pipe open after its program ends: a small thread waits for the end
// and closes the console, which ends the reader's read.

import "base:runtime"
import "core:strings"
import "core:sync"
import "core:thread"
import win "core:sys/windows"

@(private = "file") HPCON :: distinct rawptr
@(private = "file") PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE :: 0x00020016

@(private = "file")
STARTUPINFOEXW :: struct {
	StartupInfo:     win.STARTUPINFOW,
	lpAttributeList: rawptr,
}

foreign import kernel32 "system:Kernel32.lib"

@(private = "file", default_calling_convention = "system")
foreign kernel32 {
	CreatePseudoConsole :: proc(size: win.COORD, input, output: win.HANDLE, flags: win.DWORD, pc: ^HPCON) -> win.HRESULT ---
	ResizePseudoConsole :: proc(pc: HPCON, size: win.COORD) -> win.HRESULT ---
	ClosePseudoConsole  :: proc(pc: HPCON) ---
	InitializeProcThreadAttributeList :: proc(list: rawptr, count: win.DWORD, flags: win.DWORD, size: ^win.SIZE_T) -> win.BOOL ---
	UpdateProcThreadAttribute :: proc(list: rawptr, flags: win.DWORD, attribute: win.DWORD_PTR, value: rawptr, size: win.SIZE_T, previous: rawptr, return_size: ^win.SIZE_T) -> win.BOOL ---
	DeleteProcThreadAttributeList :: proc(list: rawptr) ---
	CancelSynchronousIo :: proc(thread: win.HANDLE) -> win.BOOL ---
}

Pty :: struct {
	console:  HPCON,
	input:    win.HANDLE,   // what we write: the program's input
	output:   win.HANDLE,   // what we read: what the program wrote
	process:  win.HANDLE,
	pid:      int,
	reader:   win.HANDLE,   // the thread that reads, for interrupt (CancelSynchronousIo)
	ended:    bool,         // (atomic)
	closed:   bool,         // (atomic) the console closed
	lock:     sync.Mutex,   // (the console's close against a resize)
	waiter:   ^thread.Thread,
	exit:     Exit,
	waited:   bool,
}

// Starts `o.command` on a new pseudo console.
start :: proc(o: Options, allocator := context.allocator) -> (p: ^Pty, err: Error) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	in_read, in_write, out_read, out_write: win.HANDLE
	if !win.CreatePipe(&in_read, &in_write, nil, 0) { return nil, .No_Terminal }
	if !win.CreatePipe(&out_read, &out_write, nil, 0) {
		win.CloseHandle(in_read); win.CloseHandle(in_write)
		return nil, .No_Terminal
	}
	cols, rows := o.cols != 0 ? o.cols : DEFAULT_COLS, o.rows != 0 ? o.rows : DEFAULT_ROWS
	console: HPCON
	hr := CreatePseudoConsole({X = i16(cols), Y = i16(rows)}, in_read, out_write, 0, &console)
	// (the console holds its own copies of its ends)
	win.CloseHandle(in_read)
	win.CloseHandle(out_write)
	if hr < 0 {
		win.CloseHandle(in_write); win.CloseHandle(out_read)
		return nil, .No_Terminal
	}
	ok := false
	defer if !ok {
		ClosePseudoConsole(console)
		win.CloseHandle(in_write); win.CloseHandle(out_read)
	}

	size: win.SIZE_T
	InitializeProcThreadAttributeList(nil, 1, 0, &size)
	list := make([]u64, (int(size) + 7) / 8, context.temp_allocator)
	if !InitializeProcThreadAttributeList(raw_data(list), 1, 0, &size) { return nil, .Not_Started }
	defer DeleteProcThreadAttributeList(raw_data(list))
	if !UpdateProcThreadAttribute(raw_data(list), 0, PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE, rawptr(console), size_of(HPCON), nil, nil) { return nil, .Not_Started }

	si: STARTUPINFOEXW
	si.StartupInfo.cb = size_of(STARTUPINFOEXW)
	// (STARTF_USESTDHANDLES with nil handles prevents NtCreateUserProcess from duplicating the parent's redirected
	// stdin/stdout/stderr pipes into the child instead of letting ConPTY bind the child's handles to the pseudoconsole)
	si.StartupInfo.dwFlags = win.STARTF_USESTDHANDLES
	si.lpAttributeList = raw_data(list)
	command := o.command
	if len(command) == 0 { command = {default_shell(context.temp_allocator)} }
	line := win.utf8_to_wstring(command_line(command))
	dir: win.wstring = nil
	if o.dir != "" { dir = win.utf8_to_wstring(o.dir) }
	env: rawptr = nil
	if o.env != nil {
		b := make([dynamic]u16, context.temp_allocator)
		for kv in o.env {
			w := win.utf8_to_utf16(kv, context.temp_allocator)
			append(&b, ..w)
			append(&b, 0)
		}
		append(&b, 0)
		env = raw_data(b)
	}
	pi: win.PROCESS_INFORMATION
	if !win.CreateProcessW(nil, line, nil, nil, false, win.EXTENDED_STARTUPINFO_PRESENT | win.CREATE_UNICODE_ENVIRONMENT, env, dir, &si.StartupInfo, &pi) {
		return nil, .Not_Started
	}
	win.CloseHandle(pi.hThread)
	p = new(Pty, allocator)
	p^ = {console = console, input = in_write, output = out_read, process = pi.hProcess, pid = int(pi.dwProcessId)}
	ok = true
	p.waiter = thread.create_and_start_with_poly_data(p, proc(p: ^Pty) {
		win.WaitForSingleObject(p.process, win.INFINITE)
		console_close(p)
	})
	return p, .None
}

// (once: after the program's end, or at destroy; its output then ends)
@(private = "file")
console_close :: proc(p: ^Pty) {
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	if sync.atomic_exchange(&p.closed, true) { return }
	ClosePseudoConsole(p.console)
}

read :: proc(p: ^Pty, buf: []u8) -> (n: int, ok: bool) {
	if p.reader == nil { p.reader = win.OpenThread(win.THREAD_TERMINATE, false, win.GetCurrentThreadId()) }
	for !sync.atomic_load(&p.ended) {
		got: win.DWORD
		if !win.ReadFile(p.output, raw_data(buf), win.DWORD(len(buf)), &got, nil) || got == 0 { break }
		return int(got), true
	}
	sync.atomic_store(&p.ended, true)
	return 0, false
}

write :: proc(p: ^Pty, data: []u8) -> bool {
	rest := data
	for len(rest) > 0 {
		put: win.DWORD
		if !win.WriteFile(p.input, raw_data(rest), win.DWORD(min(len(rest), 1 << 20)), &put, nil) { return false }
		rest = rest[put:]
	}
	return true
}

resize :: proc(p: ^Pty, cols, rows: u16, cell_w: u16 = 0, cell_h: u16 = 0) -> bool {
	sync.lock(&p.lock)
	defer sync.unlock(&p.lock)
	if p.closed { return false }
	return ResizePseudoConsole(p.console, {X = i16(cols), Y = i16(rows)}) >= 0
}

interrupt :: proc(p: ^Pty) {
	sync.atomic_store(&p.ended, true)
	if p.reader != nil { CancelSynchronousIo(p.reader) }
}

// Windows has no hang-up: the console's close ends its programs.
hangup :: proc(p: ^Pty) { console_close(p) }

wait :: proc(p: ^Pty) -> Exit {
	if p.waited { return p.exit }
	win.WaitForSingleObject(p.process, win.INFINITE)
	code: win.DWORD
	win.GetExitCodeProcess(p.process, &code)
	p.waited, p.exit = true, {code = int(code)}
	return p.exit
}

exited :: proc(p: ^Pty) -> (e: Exit, done: bool) {
	if p.waited { return p.exit, true }
	if win.WaitForSingleObject(p.process, 0) != win.WAIT_OBJECT_0 { return }
	return wait(p), true
}

destroy :: proc(p: ^Pty) {
	if p == nil { return }
	console_close(p)
	if !p.waited {
		win.TerminateProcess(p.process, 1)
	}
	thread.join(p.waiter)
	thread.destroy(p.waiter)
	win.CloseHandle(p.input)
	win.CloseHandle(p.output)
	win.CloseHandle(p.process)
	if p.reader != nil { win.CloseHandle(p.reader) }
	free(p)
}

process_id :: proc(p: ^Pty) -> int { return p.pid }

// The deepest process under the shell (the console's own host left out): what runs in the pane.
foreground :: proc(p: ^Pty, allocator := context.allocator) -> (f: Foreground, ok: bool) {
	snap := win.CreateToolhelp32Snapshot(win.TH32CS_SNAPPROCESS, 0)
	if snap == win.INVALID_HANDLE_VALUE { return }
	defer win.CloseHandle(snap)
	Entry :: struct { pid, parent: u32, name: string }
	all := make([dynamic]Entry, context.temp_allocator)
	e := win.PROCESSENTRY32W{dwSize = size_of(win.PROCESSENTRY32W)}
	for more := win.Process32FirstW(snap, &e); more; more = win.Process32NextW(snap, &e) {
		name, _ := win.wstring_to_utf8(win.wstring(&e.szExeFile[0]), -1, context.temp_allocator)
		append(&all, Entry{e.th32ProcessID, e.th32ParentProcessID, name})
	}
	at := u32(p.pid)
	at_name := ""
	for e in all { if e.pid == at { at_name = e.name } }
	for depth := 0; depth < 32; depth += 1 {
		next := u32(0)
		for e in all {
			low := strings.to_lower(e.name, context.temp_allocator)
			if e.parent == at && low != "conhost.exe" && low != "openconsole.exe" { next = e.pid; at_name = e.name }
		}
		if next == 0 { break }
		at = next
	}
	return {pid = int(at), name = strings.clone(strings.trim_suffix(at_name, ".exe"), allocator)}, at_name != ""
}

// (another process's folder is not readable on Windows without its memory: the shell says it with OSC 7)
shell_dir :: proc(p: ^Pty, allocator := context.allocator) -> string { return "" }

// PowerShell 7 when it is on the PATH, else Windows PowerShell, else %COMSPEC%.
default_shell :: proc(allocator := context.allocator) -> string {
	for name in ([]string{"pwsh.exe", "powershell.exe"}) {
		if path, found := on_path(name); found { return strings.clone(path, allocator) }
	}
	spec := win.utf8_to_wstring("COMSPEC")
	buf: [512]u16
	n := win.GetEnvironmentVariableW(spec, &buf[0], len(buf))
	if n > 0 && n < len(buf) {
		s, _ := win.wstring_to_utf8(win.wstring(&buf[0]), int(n), allocator)
		return s
	}
	return strings.clone("cmd.exe", allocator)
}

@(private = "file")
on_path :: proc(name: string) -> (path: string, ok: bool) {
	buf: [32768]u16
	n := win.GetEnvironmentVariableW(win.utf8_to_wstring("PATH"), &buf[0], len(buf))
	if n == 0 || n >= len(buf) { return }
	search, _ := win.wstring_to_utf8(win.wstring(&buf[0]), int(n), context.temp_allocator)
	for dir in strings.split(search, ";", context.temp_allocator) {
		if len(dir) < 3 || dir[1] != ':' { continue }   // (absolute folders only)
		candidate := strings.concatenate({strings.trim_right(dir, "\\/"), "\\", name}, context.temp_allocator)
		attrs := win.GetFileAttributesW(win.utf8_to_wstring(candidate))
		if attrs != win.INVALID_FILE_ATTRIBUTES && attrs & win.FILE_ATTRIBUTE_DIRECTORY == 0 { return candidate, true }
	}
	return
}

environment_now :: proc(allocator := context.allocator) -> []string {
	out := make([dynamic]string, allocator)
	block := win.GetEnvironmentStringsW()
	if block == nil { return out[:] }
	defer win.FreeEnvironmentStringsW(block)
	at := ([^]u16)(block)
	i := 0
	for at[i] != 0 {
		j := i
		for at[j] != 0 { j += 1 }
		s, _ := win.utf16_to_utf8(at[i:j], allocator)
		if !strings.has_prefix(s, "=") { append(&out, s) }   // (the hidden per-drive folders)
		i = j + 1
	}
	return out[:]
}

// The command line Windows' programs parse back into the same arguments (CommandLineToArgvW's rules).
command_line :: proc(args: []string) -> string {
	b := strings.builder_make(context.temp_allocator)
	for a, i in args {
		if i > 0 { strings.write_byte(&b, ' ') }
		if a != "" && strings.index_any(a, " \t\"") < 0 { strings.write_string(&b, a); continue }
		strings.write_byte(&b, '"')
		slashes := 0
		for c in transmute([]u8)a {
			switch c {
			case '\\': slashes += 1
			case '"':
				for _ in 0 ..< 2 * slashes + 1 { strings.write_byte(&b, '\\') }
				strings.write_byte(&b, '"')
				slashes = 0
				continue
			case:
				for _ in 0 ..< slashes { strings.write_byte(&b, '\\') }
				slashes = 0
				strings.write_byte(&b, c)
				continue
			}
		}
		for _ in 0 ..< 2 * slashes { strings.write_byte(&b, '\\') }
		strings.write_byte(&b, '"')
	}
	return strings.to_string(b)
}
