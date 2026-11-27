package shellserver

// OSC 7577, the Program Resume Protocol (revision 0.5, superlogical.com/rex/docs/build/program-resume): a program says
// how to bring it back after a restart. Its report is `pid=..:time=..:argv=b64,b64:cwd=b64:mac=hex`; the mac is the
// SHA-256 of the body before ":mac=", a colon, and the pane's token (OSC7577_TOKEN, given to the pane's first process,
// new for each pane and each start). A report that fails the mac or is off by more than a minute is ignored; one that
// is malformed is rejected (the owner's record goes). The record runs after a restart only if a trust rule names its
// program: none does by default (src/md/features/resume.md).

import "core:encoding/base64"
import "core:strconv"
import "core:strings"
import "core:time"
import "core:unicode/utf8"

Resume_Record :: struct {
	pid:   int,
	time:  i64,
	argv:  []string,   // (owned)
	cwd:   string,     // (owned)
}

RESUME_WINDOW_S :: 60
RESUME_MOST     :: 16 * 1024   // a report longer than this is ignored

resume_free :: proc(r: ^Resume_Record) {
	for a in r.argv { delete(a) }
	delete(r.argv)
	delete(r.cwd)
	r^ = {}
}

Resume_Outcome :: enum u8 { Ignored, Rejected, Recorded, Cleared }

// A report's body (after "7577;") against the pane's token at `now`: the pane's record changes. True: it changed.
resume_report :: proc(p: ^Pane, body: string, now: time.Time) -> bool {
	r, outcome := resume_parse(body, p.token, now, p.resume.time, p.resume.pid)
	switch outcome {
	case .Ignored:  return false
	case .Rejected, .Cleared:
		had := p.resume.argv != nil
		resume_free(&p.resume)
		return had
	case .Recorded:
		resume_free(&p.resume)
		p.resume = r
		return true
	}
	return false
}

// What a report says, checked: the mac first, the time, then every key strictly.
resume_parse :: proc(body, token: string, now: time.Time, last_time: i64, last_pid: int) -> (r: Resume_Record, outcome: Resume_Outcome) {
	if len(body) > RESUME_MOST || body == "?" || token == "" { return }
	at := strings.last_index(body, ":mac=")
	if at < 0 { return }
	mac := body[at + 5:]
	if len(mac) != 64 { return }
	if mac_of(body[:at], token) != mac { return }
	// the keys
	seen := make(map[string]string, allocator = context.temp_allocator)
	for pair in strings.split(body[:at], ":", context.temp_allocator) {
		eq := strings.index_byte(pair, '=')
		if eq <= 0 { return r, .Rejected }
		key, value := pair[:eq], pair[eq + 1:]
		for ch in key { if ch < 'a' || ch > 'z' { return r, .Rejected } }
		for ch in transmute([]u8)value {
			ok := ch >= 'A' && ch <= 'Z' || ch >= 'a' && ch <= 'z' || ch >= '0' && ch <= '9' || ch == '_' || ch == '.' || ch == ',' || ch == '+' || ch == '/' || ch == '=' || ch == '-'
			if !ok { return r, .Rejected }
		}
		if key in seen { return r, .Rejected }
		seen[key] = value
	}
	t, has_time := strconv.parse_i64(seen["time"])
	if !has_time || t <= 0 { return }
	delta := t - time.time_to_unix(now)
	if delta > RESUME_WINDOW_S || delta < -RESUME_WINDOW_S { return }
	pid, has_pid := strconv.parse_int(seen["pid"])
	if !has_pid || pid <= 0 { return r, .Rejected }
	if pid == last_pid && t < last_time { return }
	if need, has := seen["need"]; has {
		known := [?]string{"pid", "time", "argv", "cwd", "clear", "need", "mac"}
		for k in strings.split(need, ",", context.temp_allocator) {
			found := false
			for x in known { if x == k { found = true } }
			if !found { return r, .Rejected }
		}
	}
	_, has_argv := seen["argv"]
	_, has_clear := seen["clear"]
	if has_argv == has_clear { return r, .Rejected }
	if has_clear {
		if seen["clear"] != "1" { return r, .Rejected }
		return r, .Cleared
	}
	argv := make([dynamic]string)
	ok := false
	defer if !ok { for a in argv { delete(a) }; delete(argv) }
	for elem, i in strings.split(seen["argv"], ",", context.temp_allocator) {
		text, good := decode_text(elem)
		if !good { return r, .Rejected }
		if i == 0 && (text == "" || strings.has_prefix(text, "-") || !(strings.has_prefix(text, "/") || !strings.contains_rune(text, '/'))) {
			delete(text)
			return r, .Rejected
		}
		append(&argv, text)
	}
	if len(argv) == 0 { return r, .Rejected }
	cwd := ""
	if c, has := seen["cwd"]; has {
		text, good := decode_text(c)
		if !good || !strings.has_prefix(text, "/") && !(len(text) > 2 && text[1] == ':') { return r, .Rejected }
		cwd = text
	}
	ok = true
	return {pid = pid, time = t, argv = argv[:], cwd = cwd}, .Recorded
}

// base64 (padding optional, correct when present) of UTF-8 with no control character. "" with ok: an empty element.
@(private = "file")
decode_text :: proc(b64: string) -> (text: string, ok: bool) {
	if b64 == "" { return "", true }
	s := b64
	if len(s) % 4 != 0 {
		if strings.contains_rune(s, '=') { return }
		s = strings.concatenate({s, strings.repeat("=", 4 - len(s) % 4, context.temp_allocator)}, context.temp_allocator)
	}
	raw, err := base64.decode(s, allocator = context.temp_allocator)
	if err != nil || !utf8.valid_string(string(raw)) { return }
	for r in string(raw) { if r < 0x20 || r == 0x7f || r >= 0x80 && r <= 0x9f { return } }
	return strings.clone(string(raw)), true
}

// Whether a trust rule names the record's program (its file's name, or its whole path).
resume_trusted :: proc(s: ^Server, r: ^Resume_Record) -> bool {
	if len(r.argv) == 0 { return false }
	prog := r.argv[0]
	base := prog[strings.last_index_any(prog, "/\\") + 1:]
	for rule in s.trust { if rule == prog || rule == base { return true } }
	return false
}

// The command typed in a shell, each argument quoted for a POSIX shell (Windows: PowerShell's quotes).
resume_command_line :: proc(argv: []string, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	for a, i in argv {
		if i > 0 { strings.write_byte(&b, ' ') }
		strings.write_byte(&b, '\'')
		for ch in transmute([]u8)a {
			if ch == '\'' { strings.write_string(&b, "'\\''") } else { strings.write_byte(&b, ch) }
		}
		strings.write_byte(&b, '\'')
	}
	return strings.to_string(b)
}
