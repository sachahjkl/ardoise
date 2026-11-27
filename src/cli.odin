package ardoise

// The command line: the server's API (shellserver's methods) from a shell or a script. Every verb is one or two calls;
// `api` calls any method by its name with its JSON. The server is started when none runs. The output is plain text,
// or JSON with --json; the exit code is the command's for run --wait.

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "gt:cli"
import "gt:process"
import ss "shellserver"

cli_main :: proc(args: []string) -> cli.Exit {
	verb := args[0]
	rest := args[1:]
	as_json := false
	host := ""
	kept := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(rest); i += 1 {
		switch {
		case rest[i] == "--json":                        as_json = true
		case rest[i] == "--host" && i + 1 < len(rest):   i += 1; host = rest[i]
		case strings.has_prefix(rest[i], "--host="):     host = rest[i][len("--host="):]
		case:                                            append(&kept, rest[i])
		}
	}
	rest = kept[:]
	if verb == "events" {
		return cli_events(host)
	}
	c, why := cli_connect(host, {})
	if c == nil { fmt.eprintfln("ardoise %s: %s", verb, why); return .Failed }
	defer ss.client_destroy(c)
	call :: proc(c: ^ss.Client, method, params: string, bound := 30 * time.Second) -> (json.Value, bool) {
		result, why := ss.client_call_wait(c, method, params, bound, context.temp_allocator)
		if why != "" { fmt.eprintfln("ardoise: %s: %s", method, why); return nil, false }
		v, err := json.parse_string(result, parse_integers = true, allocator = context.temp_allocator)
		if err != nil { return nil, false }
		return v, true
	}
	switch verb {
	case "ls":
		v, ok_ := call(c, "session.list", "{}")
		if !ok_ { return .Failed }
		if as_json { fmt.println(json_text_of(v)); return .Done }
		sessions, _ := json_field(v, "sessions").(json.Array)
		for sv in sessions {
			fmt.printfln("%d\t%s\t%s", json_int(sv, "id"), json_text(sv, "name"), json_text(sv, "dir"))
			tabs, _ := json_field(sv, "tabs").(json.Array)
			for tv in tabs {
				panes, _ := json_field(tv, "panes").(json.Array)
				for pv in panes {
					what := json_text(pv, "program")
					if what == "" { what = json_text(pv, "title") }
					fmt.printfln("  pane %d\t%dx%d\t%s\t%s", json_int(pv, "id"), json_int(pv, "cols"), json_int(pv, "rows"), what, json_text(pv, "pwd"))
				}
			}
		}
	case "new":
		name, dir := "", ""
		for i := 0; i < len(rest); i += 1 {
			if rest[i] == "--dir" && i + 1 < len(rest) { i += 1; dir = rest[i] } else { name = rest[i] }
		}
		if dir == "" { dir, _ = os.get_working_directory(context.temp_allocator) }
		v, ok_ := call(c, "session.new", fmt.tprintf(`{{"name":%s,"dir":%s}}`, json_quoted(name), json_quoted(dir)))
		if !ok_ { return .Failed }
		fmt.println(as_json ? json_text_of(v) : fmt.tprintf("session %d, pane %d", json_int(v, "session"), json_int(v, "pane")))
	case "run":
		wait, capture, session := false, false, i64(0)
		command := make([dynamic]string, context.temp_allocator)
		for i := 0; i < len(rest); i += 1 {
			switch {
			case rest[i] == "--wait":    wait = true
			case rest[i] == "--capture": capture, wait = true, true
			case rest[i] == "--session" && i + 1 < len(rest):
				i += 1
				session, _ = strconv.parse_i64(rest[i])
			case rest[i] == "--":        append(&command, ..rest[i + 1:]); i = len(rest)
			case:                        append(&command, ..rest[i:]); i = len(rest)
			}
		}
		if len(command) == 0 { fmt.eprintln("ardoise run: what command?"); return .Usage }
		dir, _ := os.get_working_directory(context.temp_allocator)
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "[")
		for a, i in command { if i > 0 { strings.write_byte(&b, ',') }; strings.write_string(&b, json_quoted(a)) }
		strings.write_string(&b, "]")
		params := fmt.tprintf(`{{"command":%s,"dir":%s,"wait":%v,"capture":%v,"session":%d}}`, strings.to_string(b), json_quoted(dir), wait, capture, session)
		v, ok_ := call(c, "pane.run", params, wait ? 0 : 30 * time.Second)
		if !ok_ { return .Failed }
		if as_json { fmt.println(json_text_of(v)); return .Done }
		if capture {
			// (the screen's text ends at its last character: the line's end a shell expects after it)
			out := json_text(v, "output")
			fmt.print(out)
			if out != "" && !strings.has_suffix(out, "\n") { fmt.println() }
		}
		if wait {
			code := json_int(v, "exit_code")
			return code == 0 ? .Done : cli.Exit(clamp(code, 1, 255))
		}
		fmt.printfln("pane %d", json_int(v, "pane"))
	case "capture":
		if len(rest) == 0 { fmt.eprintln("ardoise capture: which pane?"); return .Usage }
		format := "text"
		for a in rest[1:] {
			if a == "--vt" { format = "vt" }
			if a == "--html" { format = "html" }
		}
		v, ok_ := call(c, "pane.capture", fmt.tprintf(`{{"pane":%s,"format":"%s"}}`, rest[0], format))
		if !ok_ { return .Failed }
		fmt.print(as_json ? json_text_of(v) : json_text(v, "text"))
	case "send":
		if len(rest) < 2 { fmt.eprintln("ardoise send: a pane and a text"); return .Usage }
		text := strings.join(rest[1:], " ", context.temp_allocator)
		text, _ = strings.replace_all(text, "\\n", "\r", context.temp_allocator)
		_, ok_ := call(c, "pane.send", fmt.tprintf(`{{"pane":%s,"text":%s}}`, rest[0], json_quoted(text)))
		if !ok_ { return .Failed }
	case "kill":
		if len(rest) == 0 { fmt.eprintln("ardoise kill: which session?"); return .Usage }
		_, ok_ := call(c, "session.kill", fmt.tprintf(`{{"session":%s}}`, rest[0]))
		if !ok_ { return .Failed }
	case "api":
		if len(rest) == 0 { fmt.eprintln("ardoise api: list | describe <method> | call <method> [json]"); return .Usage }
		switch rest[0] {
		case "list":
			v, ok_ := call(c, "api.list", "{}")
			if !ok_ { return .Failed }
			if as_json { fmt.println(json_text_of(v)); return .Done }
			methods, _ := json_field(v, "methods").(json.Array)
			for m in methods { fmt.printfln("%-18s %s", json_text(m, "name"), json_text(m, "doc")) }
		case "describe":
			if len(rest) < 2 { return .Usage }
			v, ok_ := call(c, "api.describe", fmt.tprintf(`{{"method":%s}}`, json_quoted(rest[1])))
			if !ok_ { return .Failed }
			fmt.println(json_text_of(v))
		case "call":
			if len(rest) < 2 { return .Usage }
			params := len(rest) > 2 ? rest[2] : "{}"
			v, ok_ := call(c, rest[1], params)
			if !ok_ { return .Failed }
			fmt.println(json_text_of(v))
		case:
			return .Usage
		}
	}
	return .Done
}

// The value as JSON text again.
@(private = "file")
json_text_of :: proc(v: json.Value) -> string {
	data, err := json.marshal(v, allocator = context.temp_allocator)
	return err == nil ? string(data) : ""
}

// `ardoise events`: every event of the server, a JSON line each, until it ends or the link does.
@(private = "file")
// This computer's server (started when none runs), or another's over ssh with --host ssh://user@host.
cli_connect :: proc(host: string, hooks: ss.Client_Hooks) -> (^ss.Client, string) {
	hello := ss.Hello{client = "cli", program = APP_NAME, version = APP_VERSION, vt = VT_COMMIT}
	if host != "" { return ss.ssh_connect(host, APP_NAME, hello, hooks) }
	start := []string{process.executable_path(context.temp_allocator), "server"}
	return ss.client_connect(ss.runtime_dir(APP_NAME, context.temp_allocator), hello, hooks, start)
}

cli_events :: proc(host: string) -> cli.Exit {
	hooks := ss.Client_Hooks{event = proc(user: rawptr, event: string) { fmt.println(event) }}
	c, why := cli_connect(host, hooks)
	if c == nil { fmt.eprintfln("ardoise events: %s", why); return .Failed }
	defer ss.client_destroy(c)
	ss.client_call_wait(c, "events.subscribe", "{}", 10 * time.Second, context.temp_allocator)
	for !ss.client_ended(c) { time.sleep(100 * time.Millisecond) }
	return .Done
}
