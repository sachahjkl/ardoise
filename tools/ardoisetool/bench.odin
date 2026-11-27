package ardoisetool

// bench: the budgets of src/md/features/budgets.md, measured on this machine with an optimised build. Each is an opt-in
// test of the program (a -define, src/bench_test.odin), run here one after the other, never two at once: two would
// share the machine and lie. Their figures (the lines the tests print) go in the intent file.

import "core:fmt"
import "core:strings"
import cli "gt:cli"
import toolbox "gt:toolbox"

@(private = "file")
Bench :: struct { name, define, test, pkg: string }

@(private = "file", rodata)
BENCHES := [?]Bench{
	{"start",   "ARDOISE_START_TIMING",  "ardoise.start_timing", "src"},
	{"drain",   "PTY_DRAIN_TIMING",      "pty.drain",            "src/pty"},
	{"latency", "ARDOISE_LATENCY",       "ardoise.latency",      "src"},
	{"flood",   "ARDOISE_FLOOD_TIMING",  "ardoise.flood",        "src"},
	{"scroll",  "ARDOISE_SCROLL_TIMING", "ardoise.scroll",       "src"},
	{"resize",  "ARDOISE_RESIZE_TIMING", "ardoise.resize",       "src"},
}

run_bench :: proc(args: []string) -> cli.Exit {
	if len(args) == 0 { fmt.eprintln("bench: start|drain|latency|flood|scroll|resize|all"); return .Usage }
	chosen := make([dynamic]Bench, context.temp_allocator)
	for a in args {
		found := false
		for b in BENCHES {
			if a == "all" || a == b.name { append(&chosen, b); found = true }
		}
		if !found { fmt.eprintfln("bench: what is %s?", a); return .Usage }
	}
	o := build_options()
	if !toolbox.build_native(o.project) { return .Failed }
	for b in chosen {
		fmt.printfln("bench %s", b.name)
		extra := []string{
			"-o:speed", fmt.tprintf("-define:%s=true", b.define), fmt.tprintf("-define:ODIN_TEST_NAMES=%s", b.test),
			"-define:ODIN_TEST_THREADS=1", fmt.tprintf("-out:build/bench_%s", b.name),
		}
		if !toolbox.run(toolbox.odin_command(o.project, "test", b.pkg, extra), {echo = true}) {
			fmt.eprintfln("bench %s: failed", b.name)
			return .Failed
		}
	}
	_ = strings.contains
	return .Done
}
