package ardoise

import "core:fmt"
import "core:strings"
import "core:testing"

// Every preference of ardoise's own has its line in docs/configuration.md.
@(test)
every_preference_is_documented :: proc(t: ^testing.T) {
	doc :: #load("../docs/configuration.md", string)
	for d in PREF_DEFS {
		testing.expectf(t, strings.contains(doc, fmt.tprintf("| `%s` |", d.name)), "docs/configuration.md has no line for %s", d.name)
	}
}

// Every Action enum value is populated in ACTIONS (split across tables at init).
@(test)
every_action_is_defined :: proc(t: ^testing.T) {
	for a in Action {
		testing.expectf(t, ACTIONS[a].id != "", "ACTIONS[%v] has no id", a)
	}
}

