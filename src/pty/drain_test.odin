package pty

// The raw drain (opt-in, -define:PTY_DRAIN_TIMING=true, an optimised build): what the system's pseudo-terminal gives a
// reader that does nothing but read, for the same flood the terminal's budget uses (src/md/features/budgets.md: ardoise
// must reach 90 % of it). The flood: lines of 79 letters and a newline, 1 GiB, made by yes and head.

import "core:fmt"
import "core:testing"
import "core:time"

PTY_DRAIN_TIMING :: #config(PTY_DRAIN_TIMING, false)
FLOOD_BYTES :: 1 << 30
// (the command that writes the flood, for every measure of it)
FLOOD_COMMAND :: "yes aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa | head -c 1073741824"

@(test)
raw_drain :: proc(t: ^testing.T) {
	when !PTY_DRAIN_TIMING { return }
	when ODIN_OS == .Windows { command := []string{"cmd.exe", "/c", "type", "NUL"} } else { command := []string{"/bin/sh", "-c", FLOOD_COMMAND} }
	best := 0.0
	for _ in 0 ..< 3 {
		p, err := start({command = command, cols = 200, rows = 60})
		if !testing.expect_value(t, err, Error.None) { return }
		buf := make([]u8, 1 << 16, context.temp_allocator)
		total := 0
		began := time.tick_now()
		for {
			n, ok := read(p, buf)
			if !ok { break }
			total += n
		}
		seconds := time.duration_seconds(time.tick_since(began))
		_ = wait(p)
		destroy(p)
		rate := f64(total) / seconds / (1 << 20)
		fmt.printfln("pty drain: %d bytes in %.3f s: %.0f MiB/s", total, seconds, rate)
		best = max(best, rate)
	}
	fmt.printfln("PTY_DRAIN_MIBS %.0f", best)
}
