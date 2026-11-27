# The pieces built for the toolkit

The toolkit's rule: what more than one program needs goes in gui_toolkit, generic and configurable. Tower already has a
terminal on libghostty-vt, and Tower and ardoise share one shell server. These packages are built inside ardoise, import
nothing of it, and move as they are (their imports of `gt:` become relative paths):

| Here | In the toolkit | What it is |
|---|---|---|
| `src/vt` | `gt:vt` | libghostty-vt's whole C API, generated from its headers (`ardoisetool vt` becomes `tk vt`), the layouts checked against `ghostty_type_json`; the library's build (`build_vt` in `tools/ardoisetool/build.odin` becomes `tk build_vt`; the flake's `zig`, `ghosttyDeps`, `libghosttyVt` derivations) |
| `src/pty` | `gt:pty` | a pseudo-terminal: Linux posix_openpt and posix_spawn in a new session, Windows ConPTY; read, write, resize, interrupt, hang up, the exit code, the foreground program, the default shell, a terminal's environment. Once in the toolkit, its start takes gt:process's start lock (Windows: a handle made inheritable for another child would leak into the shell) |
| `src/termview` | `gt:term` (its next version) | gt:term grown: styled underlines, italics, wide graphemes, hyperlinks, fine scroll over libghostty's overscan, the cursor's blink and hollow shape, synchronized output, focus events, word and line selection, a fixed size; `vt_screen.odin`, the standard source over gt:vt with its lock and its two-phase update ([../features/termview.md](../features/termview.md)) |
| `src/vt/effects.odin` | `gt:vt` | a terminal's effects as Odin procedures (the library's callbacks, with a context) |

The list grows with each round; the final one is in the report of the work.
