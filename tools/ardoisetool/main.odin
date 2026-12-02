// ardoisetool: the project's machinery, one program, whatever the shell.
//
//   odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -- <command>
//   (build.sh and build.bat are its shortcuts for `build`)
//
// What it needs is on the path: git, odin, tar; tk build_native fetches the toolkit's prebuilt native library (cargo is
// only needed for `notices` metadata or local native rebuilds); Zig is fetched pinned into build/vt (libghostty-vt);
// gh for what is published; cwebp for the site. GT=<folder>: another checkout of gui_toolkit.
package ardoisetool

import changelog "gt:changelog"
import cli "gt:cli"
import release "gt:release"
import toolbox "gt:toolbox"
import ardoise_licence "../../src/licence"
import ardoise_update "../../src/update"

REPOSITORY :: "https://github.com/sachahjkl/ardoise"
when ODIN_OS == .Windows {
	PROGRAM :: "build/ardoise.exe"
} else {
	PROGRAM :: "build/ardoise"
}

project :: proc() -> toolbox.Project {
	return {
		name = "ardoise", repository = REPOSITORY, changelog = "CHANGELOG.md",
		version_file = "src/main.odin", version_line = "APP_VERSION :: ", program = PROGRAM,
		title = "Ardoise", description = DESCRIPTION,
		publisher = "Froment Software", copyright = "Copyright (c) 2026 sachahjkl",
		// (only the icons ardoise names are compiled in; the DevTools endpoint in a release too, for the live test;
		// screen readers on Windows through AccessKit)
		features = {.Lucide_Subset, .Devtools, .Accessibility},
		// (Windows: gt_native.lib (Rust compiler_builtins) and ghostty-vt-static.lib (Zig compiler_rt) both define __floatuntidf)
		link = {force_multiple = true},
		// (ardoise.com, the console launcher: a window detaches; the server, the CLI and the install's commands wait and
		// give their output and exit code through)
		launcher = {default_rule = "detach", others = "install,--install,uninstall,--uninstall,status,--status,version,--version,help,-h,--help"},
		works = WORKS[:],
	}
}

// What else the program links, for its notices. (A package array: a literal's slice would live on project's stack.)
@(rodata)
WORKS := [?]toolbox.Project_Work{
	{name = "libghostty-vt (the terminal's emulation)", licence = "MIT", file = "assets/GHOSTTY-LICENSE.txt"},
}

// What ardoise does for the person, in one line: the site, the archive, the Windows resource.
DESCRIPTION :: "Terminal"

// The `licence` and `paddle` commands: ardoise's licence (src/licence), its development pair, its Paddle catalogue.
LICENCE_TOOL :: toolbox.Licence_Tool{
	product  = ardoise_licence.PRODUCT,
	// (the development pair's private key, public on purpose: "ardoise-dev-licence-test-seed-1!")
	dev_seed = "YXJkb2lzZS1kZXYtbGljZW5jZS10ZXN0LXNlZWQtMSE",
	hint     = "Open this file with Ardoise (Settings > General > Licence, Choose a file), or paste the key there.",
	paddle   = {name = "Ardoise User License", description = "A personal, perpetual licence of Ardoise, the terminal.", amounts = "supporter=1500", currency = "EUR"},
}

// What goes beside the program in a release's archive: the file, and its name there (on Windows, the Agility SDK
// licence accompanies the embedded Direct3D 12 runtime).
when ODIN_OS == .Windows {
	@(rodata)
	RELEASE_FILES := [?][2]string{
		{"README.md", "README.md"}, {"LICENSE", "LICENSE"}, {"CHANGELOG.md", "CHANGELOG.md"},
		{"THIRD-PARTY-NOTICES", "THIRD-PARTY-NOTICES"},
		{"ext/gui_toolkit/src/lucide/LICENSE.txt", "LUCIDE-LICENSE.txt"},
		{"ext/gui_toolkit/build/D3D12/LICENSE-Agility-SDK.txt", "LICENSE-Agility-SDK.txt"},
	}
} else {
	@(rodata)
	RELEASE_FILES := [?][2]string{
		{"README.md", "README.md"}, {"LICENSE", "LICENSE"}, {"CHANGELOG.md", "CHANGELOG.md"},
		{"THIRD-PARTY-NOTICES", "THIRD-PARTY-NOTICES"},
		{"ext/gui_toolkit/src/lucide/LICENSE.txt", "LUCIDE-LICENSE.txt"},
	}
}

// ardoise's texts, from its code, into i18n/<language>.txt (the program embeds them).
I18N := toolbox.I18n_Catalogues{dirs = {"src"}, folder = "i18n"}

commands :: proc() -> []toolbox.Command {
	p := project()
	b := toolbox.build_commands(build_options())
	r := release.commands({project = p, dist = "build/dist", files = RELEASE_FILES[:], check = proc() -> cli.Exit { return toolbox.ended(toolbox.program_check(build_options())) }, update = ardoise_update.PRODUCT})
	l := toolbox.licence_commands(LICENCE_TOOL)
	list := make([dynamic]toolbox.Command, context.temp_allocator)
	append(&list,
		b[0], b[1], b[2],
		toolbox.Command{name = "vt", usage = "[--check] [--headers folder]: src/vt/vt_gen.odin, all of libghostty-vt's C API, from its headers", run = run_vt},
		toolbox.Command{name = "shots", usage = "[--out folder]: the pictures of the README and the site, the program's own frames, headless", run = run_shots},
		toolbox.Command{name = "bench", usage = "start|latency|flood|scroll|resize|all [--runs n]: the budgets of src/md/features/budgets.md, measured on this machine (an optimised build)", run = run_bench},
		toolbox.logo_command(logo()),
		r[0], r[1], r[2],
		toolbox.Command{name = "update", usage = "keygen <file> | pubkey | manifest <program> <version> - <out> | verify <manifest> -: ardoise's update key and manifests", run = proc(args: []string) -> cli.Exit { return toolbox.update_command(ardoise_update.PRODUCT, args) }},
		changelog.command(p),
		toolbox.i18n_command(I18N),
		toolbox.notices_command(p),
		site_command(),
		l[0], l[1],
	)
	return list[:]
}

main :: proc() {
	toolbox.tool_main("ardoisetool", commands(), toolbox.ROOT_MARK_DEFAULT)
}
