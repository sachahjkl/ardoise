package ardoisetool

// build, test, check: the toolkit's (toolbox.build_commands), the same steps on a laptop and in the CI. What is ardoise's
// own is libghostty-vt, Ghostty's terminal emulation: built before any odin command of the program (prepare), from the
// commit of its tag vt-1.0.0 with Zig 0.17.0 pinned by SHA-256, into build/vt and nowhere else. The flake builds the same
// library itself and puts it there with its stamp, so that a Nix build fetches nothing. (This part moves to the toolkit
// as `tk build_vt` with src/vt: src/md/infrastructure/toolkit-pieces.md.)

import "core:fmt"
import "core:os"
import "core:strings"
import changelog "gt:changelog"
import toolbox "gt:toolbox"

VT_OUT     :: "build/vt"
VT_SOURCE  :: VT_OUT + "/ghostty"
VT_HEADERS :: VT_SOURCE + "/include/ghostty/vt"

GHOSTTY_COMMIT :: "0fa3d577a5614150ff8e2c152de5fb9d5c6d2dec"
GHOSTTY_REMOTE :: "https://github.com/ghostty-org/ghostty.git"
ZIG_VERSION    :: "0.17.0"

when ODIN_OS == .Windows {
	VT_LIB          :: VT_OUT + "/ghostty-vt-static.lib"
	VT_BUILT_SUFFIX :: "ghostty-vt-static.lib"
	VT_TARGET       :: "x86_64-windows-msvc"
	ZIG_SYSTEM      :: "windows"
	ZIG_ARCHIVE     :: ".zip"
	ZIG_SHA256      :: "b5663f69581dcf391293fbf16c06cb80d81d806545ce618b4d0bab7f0eb8c428"
} else {
	VT_LIB          :: VT_OUT + "/libghostty-vt.a"
	VT_BUILT_SUFFIX :: "libghostty-vt.a"
	VT_TARGET       :: "x86_64-linux-gnu"
	ZIG_SYSTEM      :: "linux"
	ZIG_ARCHIVE     :: ".tar.xz"
	ZIG_SHA256      :: "1cbe9df9f27e6b78d14ccbca43b6703a404ef79ef1c463de901d7f088d4e2026"
}
ZIG_NAME :: "zig-x86_64-" + ZIG_SYSTEM + "-" + ZIG_VERSION

// The packages that have tests. One thread for the program's: its tests share one interface. The pieces that move to
// the toolkit have their own.
@(rodata) TESTS := [?]toolbox.Test_Package{
	{path = "src", one_thread = true}, {path = "src/vt"}, {path = "src/termview", one_thread = true}, {path = "src/rex"},
}
@(rodata) CHECKS := [?]toolbox.Build_Check{check_vt_binding}

build_options :: proc() -> toolbox.Build_Options {
	p := project()
	// (notices: the archive ships THIRD-PARTY-NOTICES, so check keeps it up to date)
	return {
		project = p, changelog_command = changelog.command(p), tests = TESTS[:], catalogues = I18N, notices = true,
		prepare = prepare_vt, checks = CHECKS[:], iterate = .Dev, fresh = true, pinned_odin = true,
	}
}

// (where the headers are: a build of the emulation brings them; the flake's build keeps only the library, and then the
// binding is checked on the machines that have them)
@(private = "file")
check_vt_binding :: proc(p: toolbox.Project) -> bool { return !os.exists(VT_HEADERS) || vt_gen_run(VT_HEADERS, true) }

@(private = "file")
prepare_vt :: proc(p: toolbox.Project) -> bool {
	if !build_vt(false) { return false }
	// Windows: test executables live in build/ and need WARP 1.0.22 (Shader Model 6.9) beside them;
	// tk fetch_d3d12 fetches it into <gt>/build/d3d10warp.dll (never shipped by package).
	when ODIN_OS == .Windows {
		src := fmt.tprintf("%s/build/d3d10warp.dll", toolbox.toolkit_dir(p))
		dst := "build/d3d10warp.dll"
		if os.exists(src) && !os.exists(dst) {
			if os.copy_file(dst, src) != nil { fmt.eprintfln("prepare: cannot copy %s to %s", src, dst); return false }
		}
	}
	return true
}

read_text :: proc(path: string) -> string {
	data, err := os.read_entire_file(path, context.temp_allocator)
	return err == nil ? string(data) : ""
}

// A folder, with its parents. (make_directory_all says .Exist for one that is there, on Linux.)
make_folder :: proc(path: string) -> bool {
	err := os.make_directory_all(path)
	if err == nil || os.is_directory(path) { return true }
	fmt.eprintfln("cannot make the folder %s: %v", path, err)
	return false
}

run :: proc(cmd: ..string) -> bool { return toolbox.run(cmd, {echo = true}) }

// Every file under `dir`.
files_under :: proc(dir: string, out: ^[dynamic]string) {
	entries, err := os.read_all_directory_by_path(dir, context.temp_allocator)
	if err != nil { return }
	for e in entries {
		if e.type == .Directory { files_under(e.fullpath, out); continue }
		append(out, e.fullpath)
	}
}

// Zig, checked against its SHA-256 before anything of it runs (or the pinned one already on PATH from nix develop).
@(private = "file")
fetch_zig :: proc() -> (zig: string, ok: bool) {
	if out, code := toolbox.capture({"zig", "version"}); code == 0 && strings.trim_space(out) == ZIG_VERSION {
		return "zig", true
	}
	relative := fmt.tprintf("%s/%s/zig%s", VT_OUT, ZIG_NAME, toolbox.EXE_SUFFIX)
	// (not os.get_absolute_path: on Linux it fails for what is not there yet)
	here, err := os.get_working_directory(context.temp_allocator)
	if err != nil { fmt.eprintfln("build: no working directory: %v", err); return }
	absolute := fmt.tprintf("%s/%s", here, relative)
	if os.exists(relative) { return absolute, true }
	archive := VT_OUT + "/zig" + ZIG_ARCHIVE
	url := fmt.tprintf("https://ziglang.org/download/%s/%s%s", ZIG_VERSION, ZIG_NAME, ZIG_ARCHIVE)
	if why := toolbox.download_pinned(url, archive, ZIG_SHA256); why != "" { fmt.eprintfln("build: Zig: %s", why); return }
	if !run("tar", "-xf", archive, "-C", VT_OUT) { return }
	_ = os.remove(archive)
	return absolute, true
}

// The stamp of the library: what it is built from. The flake writes the same one beside the library it built.
vt_stamp :: proc() -> string {
	when ODIN_OS == .Windows {
		return GHOSTTY_COMMIT + " " + ZIG_VERSION + " " + ZIG_SYSTEM + " nocrt"
	} else {
		return GHOSTTY_COMMIT + " " + ZIG_VERSION + " " + ZIG_SYSTEM
	}
}

// Windows: Zig bundles compiler_rt.obj into ghostty-vt-static.lib, whose COFF weak externals (e.g. __floatuntidf)
// collide with Rust's compiler_builtins in gt_native.lib under radlink (which ignores /FORCE:MULTIPLE). Removing
// compiler_rt.obj lets gt_native.lib supply the shared compiler intrinsics with zero duplicate symbols.
@(private = "file")
strip_vt_compiler_rt :: proc(lib_path: string) -> bool {
	when ODIN_OS == .Windows {
		out, code := toolbox.capture({"lib", "/NOLOGO", "/LIST", lib_path})
		if code != 0 { fmt.eprintfln("build: lib /LIST %s failed", lib_path); return false }
		for raw in strings.split_lines(out, context.temp_allocator) {
			member := strings.trim_space(raw)
			if !strings.has_suffix(member, "compiler_rt.obj") { continue }
			if !run("lib", "/NOLOGO", fmt.tprintf("/REMOVE:%s", member), lib_path, fmt.tprintf("/OUT:%s", lib_path)) {
				return false
			}
		}
	}
	return true
}

// libghostty-vt in build/vt, unless its stamp says it is already the one pinned. Zig 0.17.0's build runner crashes at
// random while it fetches lazy packages during a build on a cold cache: every package is fetched first (--fetch=all),
// then the build fetches nothing. ReleaseFast: a debug build of the emulation is very slow, and the parser's speed is
// the terminal's throughput. The target: the ABI of the linker Odin uses.
build_vt :: proc(force: bool) -> bool {
	stamp_file := VT_OUT + "/STAMP"
	if !force && os.exists(VT_LIB) && strings.trim_space(read_text(stamp_file)) == vt_stamp() {
		fmt.printfln("libghostty-vt up to date in %s", VT_OUT)
		return true
	}
	if !make_folder(VT_OUT) { return false }
	zig, has_zig := fetch_zig()
	if !has_zig { return false }
	if !os.exists(VT_SOURCE + "/.git") {
		if !make_folder(VT_SOURCE) { return false }
		if !run("git", "-C", VT_SOURCE, "init", "-q") { return false }
		if !run("git", "-C", VT_SOURCE, "remote", "add", "origin", GHOSTTY_REMOTE) { return false }
	}
	if !run("git", "-C", VT_SOURCE, "fetch", "-q", "--depth", "1", "origin", GHOSTTY_COMMIT) { return false }
	if !run("git", "-C", VT_SOURCE, "-c", "advice.detachedHead=false", "checkout", "-q", "--force", GHOSTTY_COMMIT) { return false }
	if !toolbox.run({zig, "build", "--fetch=all"}, {dir = VT_SOURCE, echo = true}) { return false }
	if !toolbox.run({zig, "build", "-Demit-lib-vt=true", "-Doptimize=ReleaseFast", "-Dtarget=" + VT_TARGET}, {dir = VT_SOURCE, echo = true}) { return false }
	made := make([dynamic]string, context.temp_allocator)
	files_under(VT_SOURCE + "/zig-out/lib", &made)
	for f in made {
		if !strings.has_suffix(f, VT_BUILT_SUFFIX) { continue }
		if os.copy_file(VT_LIB, f) != nil { return false }
		if !strip_vt_compiler_rt(VT_LIB) { return false }
		if os.write_entire_file(stamp_file, transmute([]byte)vt_stamp()) != nil { return false }
		fmt.printfln("built %s", VT_LIB)
		return true
	}
	fmt.eprintfln("build: Zig made no %s", VT_BUILT_SUFFIX)
	return false
}
