package ardoise

// `ardoise server`: the sessions' server of this account, without a window (shellserver). Started by the first window
// or command that finds none, it leaves their session (a terminal closed does not end it) and ends a while after its
// last session and client went. `--stdio`: no server, a bridge from the standard input and output to this machine's
// server (started if none runs): what `ssh host ardoise server --stdio` runs for a window on another computer.

import "core:fmt"
import "core:os"
import "core:strings"
import "gt:cli"
import "gt:process"
import ss "shellserver"

// The server ends this long after its last session and its last client went.
SERVER_IDLE_MS :: 10_000.0

server_main :: proc(args: []string) -> cli.Exit {
	stdio := false
	for a in args {
		switch a {
		case "--stdio": stdio = true
		case "--foreground":
		case:
			fmt.eprintfln("ardoise server: what is %s?", a)
			return .Usage
		}
	}
	dir := ss.runtime_dir(APP_NAME)
	if stdio {
		cmd := []string{process.executable_path(context.temp_allocator), "server"}
		return ss.bridge_stdio(dir, cmd) ? .Done : .Failed
	}
	ss.detach_session()
	shell: []string
	if s := server_shell(); s != "" { shell = strings.fields(s) }
	ok, already := ss.serve({
		dir = dir, state_dir = server_state_dir(), program = APP_NAME, version = APP_VERSION, vt_commit = VT_COMMIT,
		shell = shell, idle_exit_ms = SERVER_IDLE_MS, spare = true, restore = true, login = true,
	})
	if already { return .Done }   // (another server holds the folder: it serves)
	return ok ? .Done : .Failed
}

// The shell of the settings (terminal.shell), read from the preferences file: the server has no window, and reads it
// once at its start.
@(private = "file")
server_shell :: proc() -> string {
	data, err := os.read_entire_file(prefs_file(), context.temp_allocator)
	if err != nil { return "" }
	for line in strings.split_lines(string(data), context.temp_allocator) {
		l := strings.trim_space(line)
		if !strings.has_prefix(l, SHELL_PREF) { continue }
		rest := strings.trim_space(l[len(SHELL_PREF):])
		if !strings.has_prefix(rest, "=") { continue }
		return strings.trim(strings.trim_space(rest[1:]), "\"")
	}
	return ""
}
