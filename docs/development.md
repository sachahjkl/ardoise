# Development

## Setup

```sh
git clone --recurse-submodules https://github.com/sachahjkl/ardoise
cd ardoise
nix develop        # the pinned Formula compiler, prebuilt trame_native and libghostty-vt, the git hooks
```

Without Nix: Formula, clang and lld, fontconfig (`trame build_native` fetches the toolkit's prebuilt native library and
libghostty-vt; cargo is needed only for `notices` metadata or local native rebuilds with `TRAME_NATIVE_BUILD_LOCAL=1`).

## Apple Silicon macOS

Use macOS 13 or later, the Xcode Command Line Tools, and Formula with Darwin arm64 object support.
Install Rust with the `aarch64-apple-darwin` target. Trame builds its native text archive with Cargo and
libghostty-vt with its pinned Zig. See [Trame's macOS build guide](../ext/trame/docs/macos-build.md).

```sh
export MACOSX_DEPLOYMENT_TARGET=13.0
mkdir -p build
nice -n 16 formula --threads 2 build --target darwin --os-minimum "$MACOSX_DEPLOYMENT_TARGET" --emit obj --collection trame=ext/trame/src --collection vendor=ext/trame/vendor tools/ardoisetool -o build/ardoisetool.o
clang -arch arm64 -mmacosx-version-min="$MACOSX_DEPLOYMENT_TARGET" build/ardoisetool.o \
  -framework AppKit -framework CoreFoundation -framework CoreGraphics -framework QuartzCore -lobjc -o build/ardoisetool
./build/ardoisetool build
./build/ardoise --version
```

The tool uses Trame's build plan to link the Apple frameworks and `build/native/darwin-arm64/libghostty-vt.a`.
The version command prints `ardoise x.y.z` without opening a window. The regular `check` command includes the
Trame Darwin source check when run on Linux.

Ardoise uses AppKit and Metal. By default, the traffic lights share a row with the tabs.
Enable **The system's title bar** in Window settings to use a separate bar.
Command opens application shortcuts, including Command+, for settings.
Trame stores preferences in `~/Library/Application Support/FromentSoftware/Ardoise/prefs`.
With terminal focus, Control sends terminal input. Command+W closes the window and Command+Q quits the client.
Rex keeps the sessions in both cases. macOS launches do not forward to a running Ardoise process.

To view existing sessions, pass an explicit Rex endpoint with `-S`, set `REX_SERVER`, or use **Add a computer**.
Use an absolute Unix socket path or a plain `ws://` endpoint on a trusted network. Rex must already listen on that
endpoint. Ardoise does not start Rex or create an initial session on macOS. Direct SSH, secure WebSockets and local
Rex discovery are outside this build's scope. Use a test fixture when checking session behavior.

### macOS smoke test

The **Apple Silicon** workflow on GitHub Actions installs the DMG on macOS 26.
It checks the installed window with Launch Services and saves a screenshot.
Download the DMG and screenshot from that workflow's artifacts.

Use a disposable Apple Silicon macOS 26 VM or a fresh test account. Use only a disposable Rex fixture.

1. Open the installed bundle in Finder with no saved hosts and no `REX_SERVER` override.
   Check for **No computer connected** and the **Add a computer** button.
2. Check that the traffic lights appear to the left of the tabs and move with the window.
   Click and drag an empty part of the title row. Check that the in-window menu button is absent.
3. Use **File > Add a computer**. Check that the dialog opens while no server is connected.
   Enter the fixture's Unix socket or plain loopback WebSocket address.
4. Create a session and tab from **File**. Split a pane from **Window**. Use **View > Computers and sessions** to toggle the sidebar.
5. Press Command+, and enable **The system's title bar**. Check that the traffic lights move to a separate title bar.
   Disable the setting and check that they move back. Repeat while the sidebar is hidden.
6. With terminal focus, check that Control+C interrupts a fixture command. Select fixture text and use **Edit > Copy**.
   Use **Edit > Paste** in a settings text field. Check that Edit has only one Copy, Paste and Select All.
   Check that Command+Option+Z toggles pane zoom and that **Edit > Redo** leaves the pane layout unchanged.
7. Leave a fixture session running. Press Command+W, then reopen Ardoise and check that the session is still present.
   Repeat with Command+Q. End the fixture session after both checks.

## ardoisetool

Every step is a command of `tools/ardoisetool`. `./build.sh` is its shortcut for `build`.

```sh
formula build --emit obj --collection trame=ext/trame/src --collection vendor=ext/trame/vendor tools/ardoisetool -o build/ardoisetool.o && cc -no-pie build/ardoisetool.o -lm -ldl -lpthread -o build/ardoisetool && rm -f build/ardoisetool.o
./build/ardoisetool help
```

| Command | What it does |
|---|---|
| `build [release]` | the toolkit's native library and libghostty-vt when needed, then `build/ardoise` |
| `test [names]` | the tests of `src` and of the packages for the toolkit, with no window of the system |
| `check` | the changelog and roadmap, the binding against the headers, the scopes, platform and tool source checks, the tests, and a release build |
| `vt [--check]` | `src/vt/vt_gen.fm` from libghostty-vt's headers |
| `bench start|latency|flood|scroll|resize|all` | the budgets, measured on this machine (an optimised build) |
| `shots [--out folder]` | the README's and the site's pictures: the program's own frames, headless |
| `changelog new <type> <text>`, `check`, `preview` | a fragment of `changelog.d/`, their check, what the next version brings |
| `logo` | `assets/logo*.png`, `assets/ardoise.ico` and `.project/image.png`, drawn by the toolkit's paint package |
| `notices [--check]` | `THIRD-PARTY-NOTICES` |
| `site build|check|card` | the site |
| `i18n fr [-check]` | `i18n/fr.txt` from the code's texts |

`TRAME=<folder>` builds against another checkout of trame.

The flake's package does not read the submodule: it takes the toolkit from the input `trame` of `flake.nix`,
pinned to a commit. A move of the submodule moves the pin too: set the input's url to
`github:sachahjkl/trame/<the submodule's commit>`, then `nix flake lock`. `check` refuses a pin that is not the
submodule's commit. The flake reuses `trame`'s Formula compiler, `trame_native`, and `libghostty-vt` derivations.

## A change

- Comments and commit messages are in English. Comments say why.
- A change of design changes its intent file in `src/md` in the same commit.
- A change a person sees has its fragment in `changelog.d/`.
