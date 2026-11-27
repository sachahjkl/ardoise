#+build windows
package pty

// ConPTY with no window: what a program writes arrives, its end and its code come back, the quoting of a command line.

import "core:strings"
import "core:testing"

@(test)
prints_and_ends_with_its_code :: proc(t: ^testing.T) {
	p, err := start({command = {"cmd.exe", "/c", "echo hello& exit 3"}})
	testing.expect_value(t, err, Error.None)
	if p == nil { return }
	defer destroy(p)
	out := make([dynamic]u8, context.temp_allocator)
	buf: [4096]u8
	for {
		n, ok := read(p, buf[:])
		if !ok { break }
		append(&out, ..buf[:n])
	}
	testing.expect(t, strings.contains(string(out[:]), "hello"))
	testing.expect_value(t, wait(p).code, 3)
}

@(test)
a_command_line_reads_back :: proc(t: ^testing.T) {
	testing.expect_value(t, command_line({"a b", "c\"d", "e\\", "plain"}), "\"a b\" \"c\\\"d\" e\\ plain")
	testing.expect_value(t, command_line({"x y\\"}), "\"x y\\\\\"")
}
