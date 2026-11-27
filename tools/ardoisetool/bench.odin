package ardoisetool

// bench: the budgets of src/md/features/budgets.md, measured on this machine with an optimised build. Each is an opt-in
// test of the program (a -define), run here one after the other; their figures go in the intent file.

import "core:fmt"
import cli "gt:cli"

run_bench :: proc(args: []string) -> cli.Exit {
	fmt.eprintln("bench: not yet")
	return .Failed
}
