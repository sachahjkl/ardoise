package shellserver

// Another computer's server, over SSH: `ssh -T [-p port] user@host <program> server --stdio` bridges to that machine's
// own server (started there if none runs; the program found on its PATH or in ~/.local/bin). The identity is the SSH login: no password of the product. ardoise's window
// and Tower reach a distant server the same way.

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:thread"

// "ssh://user@host", "ssh://user@host:2222", "user@host", "ssh://user@[::1]:22". host: "user@host" as ssh takes it
// (an IPv6 address without its brackets). ok: false when it names no host, or what ssh would read as an option.
ssh_target :: proc(target: string) -> (host, port: string, ok: bool) {
	t := strings.trim_suffix(strings.trim_prefix(target, "ssh://"), "/")
	if t == "" || strings.contains_any(t, " /") || strings.has_prefix(t, "-") { return }
	user, at := "", strings.last_index_byte(t, '@')
	if at >= 0 { user, t = t[:at + 1], t[at + 1:] }
	name := t
	if strings.has_prefix(t, "[") {
		end := strings.index_byte(t, ']')
		if end < 0 { return }
		name = t[1:end]
		rest := t[end + 1:]
		if rest != "" {
			if !strings.has_prefix(rest, ":") { return }
			port = rest[1:]
		}
	} else if i := strings.index_byte(t, ':'); i >= 0 {
		name, port = t[:i], t[i + 1:]
	}
	if name == "" || strings.has_prefix(name, "-") { return }
	if t != name || port != "" {
		if port == "" && !strings.has_prefix(t, "[") { return }
		for ch in port { if ch < '0' || ch > '9' { return } }
	}
	return strings.concatenate({user, name}, context.temp_allocator), port, true
}

// A client of the server of `target` (see ssh_target), over ssh's standard input and output. `program`: the command
// that runs there ("ardoise"). BatchMode: a key or an agent, never a password prompt nobody sees.
ssh_connect :: proc(target, program: string, hello: Hello, hooks: Client_Hooks) -> (c: ^Client, why: string) {
	host, port, ok := ssh_target(target)
	if !ok { return nil, "not an ssh://user@host" }
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "ssh", "-T", "-o", "BatchMode=yes")
	if port != "" { append(&command, "-p", port) }
	// (a command ssh hands to the remote account's shell: a non-interactive one often lacks ~/.local/bin, where the
	// install puts the program. The form VAR=value command is read alike by sh, bash, zsh and fish)
	append(&command, "--", host, fmt.tprintf(`PATH="$HOME/.local/bin:$PATH" exec %s server --stdio`, program))
	in_r, in_w, err1 := os.pipe()
	if err1 != nil { return nil, "no pipe" }
	out_r, out_w, err2 := os.pipe()
	if err2 != nil { os.close(in_r); os.close(in_w); return nil, "no pipe" }
	p, err := os.process_start({command = command[:], stdin = in_r, stdout = out_w})
	os.close(in_r)
	os.close(out_w)
	if err != nil { os.close(in_w); os.close(out_r); return nil, "ssh did not start" }
	// (ssh ends when its input closes: the link's close)
	thread.run_with_poly_data(p, proc(p: os.Process) { _, _ = os.process_wait(p) })
	return client_over(file_link(out_r, in_w), hello, hooks)
}

@(private = "file")
File_Link :: struct { using link: Link, r, w: ^os.File }

@(private = "file")
file_link :: proc(r, w: ^os.File) -> ^Link {
	l := new(File_Link, runtime.heap_allocator())
	l.r, l.w = r, w
	l.read = proc(l: ^Link, buf: []u8) -> (int, bool) {
		f := (^File_Link)(l)
		n, err := os.read(f.r, buf)
		return n, err == nil && n > 0
	}
	l.write = proc(l: ^Link, data: []u8) -> bool {
		f := (^File_Link)(l)
		_, err := os.write(f.w, data)
		return err == nil
	}
	l.close = proc(l: ^Link) {
		f := (^File_Link)(l)
		if f.w != nil { os.close(f.w); f.w = nil }
	}
	l.free = proc(l: ^Link) {
		f := (^File_Link)(l)
		os.close(f.r)
		if f.w != nil { os.close(f.w) }
		free(f, runtime.heap_allocator())
	}
	return l
}
