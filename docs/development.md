# Development

## Setup

```sh
git clone --recurse-submodules https://github.com/sachahjkl/ardoise
cd ardoise
nix develop        # the pinned Formula compiler, prebuilt trame_native and libghostty-vt, the git hooks
```

Without Nix: Formula, clang and lld, fontconfig (`trame build_native` fetches the toolkit's prebuilt native library and
libghostty-vt; cargo is needed only for `notices` metadata or local native rebuilds with `TRAME_NATIVE_BUILD_LOCAL=1`).

## ardoisetool

Every step is a command of `tools/ardoisetool`. `./build.sh` is its shortcut for `build`.

```sh
formula build --emit-obj --collection trame=ext/gui_toolkit/src --collection vendor=ext/gui_toolkit/vendor tools/ardoisetool -o build/ardoisetool.o && cc -no-pie build/ardoisetool.o -lm -ldl -lpthread -o build/ardoisetool && rm -f build/ardoisetool.o
./build/ardoisetool help
```

| Command | What it does |
|---|---|
| `build [release]` | the toolkit's native library and libghostty-vt when needed, then `build/ardoise` |
| `test [names]` | the tests of `src` and of the packages for the toolkit, with no window of the system |
| `check` | the changelog and the roadmap, the binding against the headers, the scopes, `formula check` for Linux and Windows and of the tool, the tests, a release build |
| `vt [--check]` | `src/vt/vt_gen.fm` from libghostty-vt's headers |
| `bench start|latency|flood|scroll|resize|all` | the budgets, measured on this machine (an optimised build) |
| `shots [--out folder]` | the README's and the site's pictures: the program's own frames, headless |
| `changelog new <type> <text>`, `check`, `preview` | a fragment of `changelog.d/`, their check, what the next version brings |
| `logo` | `assets/logo*.png`, `assets/ardoise.ico` and `.project/image.png`, drawn by the toolkit's paint package |
| `notices [--check]` | `THIRD-PARTY-NOTICES` |
| `site build|check|card` | the site |
| `i18n fr [-check]` | `i18n/fr.txt` from the code's texts |

`TRAME=<folder>` builds against another checkout of gui_toolkit.

The flake's package does not read the submodule: it takes the toolkit from the input `gui_toolkit` of `flake.nix`,
pinned to a commit. A move of the submodule moves the pin too: set the input's url to
`github:sachahjkl/gui_toolkit/<the submodule's commit>`, then `nix flake lock`. `check` refuses a pin that is not the
submodule's commit. The flake reuses `gui_toolkit`'s Formula compiler, `trame_native`, and `libghostty-vt` derivations.

## A change

- Comments and commit messages are in English. Comments say why.
- A change of design changes its intent file in `src/md` in the same commit.
- A change a person sees has its fragment in `changelog.d/`.
