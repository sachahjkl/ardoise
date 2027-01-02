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
  -framework AppKit -framework CoreFoundation -framework CoreGraphics -framework Network \
  -framework QuartzCore -lobjc -o build/ardoisetool
./build/ardoisetool build
./build/ardoise --version
```

The tool uses Trame's build plan to link the Apple frameworks and `build/native/darwin-arm64/libghostty-vt.a`.
The version command prints `ardoise x.y.z` without opening a window. The regular `check` command includes the
Trame Darwin source check when run on Linux.

Ardoise uses AppKit and Metal. By default, the traffic lights share a row with the tabs.
Enable **The system's title bar** in Window settings to use a separate bar.
Use Command+, for settings.
Trame stores preferences in `~/Library/Application Support/FromentSoftware/Ardoise/prefs`.
With terminal focus, Control sends terminal input. Command+W closes the window and Command+Q quits the client.
Rex keeps the sessions in both cases. A second ordinary launch forwards to the running Ardoise window for that profile.
Use `--working-directory <folder>` to request a local shell there. An explicit `-S` opens a separate window.

Set the endpoint with `-S` or `REX_SERVER`, in that order. With neither, Ardoise looks for a running personal Rex server.
If none appears, use **Reconnect** to try discovery again or **Add a computer** to save an endpoint.
An ordinary Finder launch does not start Rex or create a shell.
The official Rex bundle requires macOS 15 or later. Explicit connections to running servers work on macOS 13 and 14.

Ardoise accepts an absolute Unix socket path, WebSockets and explicit `ssh://[user@]host[/absolute/socket]` endpoints.
Use `ws://` only on a trusted network. Secure WebSockets use macOS trust.
SSH uses system OpenSSH and requires an existing known-hosts entry. It does not read SSH configuration or prompt.
See [Rex transports](../src/md/features/mac-transports.md) for the address and authentication rules.

### macOS smoke test

The **Apple Silicon** workflow on GitHub Actions builds a DMG and tests the installed app.
It copies Ardoise into a private directory on macOS 26.
It checks the signature and the macOS 13 deployment target. It verifies the pinned official Rex DMG by SHA-256 before mounting.
The `installed-window` command starts Rex with a private socket, a fresh profile and an empty configuration.
It checks the official helper's status JSON against the private socket and foreground process ID.
The status checks use an explicit address with autostart off and no `REX_SERVER`.
Rex exposes no verified private selector for implicit Darwin discovery, so this test never probes the default server.
It creates a terminal and checks its text. It opens the copied bundle through Launch Services with DevTools disabled.
Trame checks the focused terminal frame and a normal quit.
The workflow artifacts include `Ardoise.dmg` and `connected.png`. The [latest release](https://github.com/sachahjkl/ardoise/releases/latest) provides the versioned DMG and checksum.
The workflow also runs counted tests for discovery, forwarding, refusal, transport, drag-and-drop and AppKit menus.
The `instance_shutdown_` tests check withdrawal while the workers still borrow the hosts.
The `app_close_` tests check the watchdog and retry after refused shutdown admission.

For a status-only check, build the tool's tests with `-D ARDOISE_REX_STATUS_TEST=true`.
Set `ARDOISE_TEST_REX_HELPER` to the absolute path of a verified Rex CLI.
Run the `installed_fixture_real_rex_reports_its_private_socket_and_pid` filter in a short, private temporary directory.
Expect one passing test. It starts no shell and opens no window.

For manual checks, use a disposable Apple Silicon macOS 26 VM or a fresh test account. Use a private Rex fixture.

1. Stop the fixture. Open the installed bundle in Finder with no saved hosts, discoverable server or `REX_SERVER` override.
   Check for **No computer connected** and the **Add a computer** button.
2. Check that the traffic lights appear to the left of the tabs and move with the window.
   Click and drag an empty part of the title row. Check that the in-window menu button is absent.
3. Start the fixture. Use **File > Add a computer**. Check that the dialog opens while no server is connected.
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
| `build [release\|debug]` | the toolkit's native library and libghostty-vt when needed, then `build/ardoise` |
| `test` | the headless tests of `src` and its packages; also the tool's fixture tests on Linux and macOS |
| `installed-window <installed .app> <new .png> <absolute Rex helper>` | the installed terminal window and its PNG on the isolated macOS 26 CI runner |
| `check` | the changelog and roadmap, the binding against the headers, the scopes, platform and tool source checks, the tests, and a release build |
| `vt [--check]` | `src/vt/vt_gen.fm` from libghostty-vt's headers |
| `bench start|latency|flood|scroll|resize|all` | the budgets, measured on this machine (an optimised build) |
| `shots [--out folder]` | the README's and the site's pictures: the program's own frames, headless |
| `changelog new <type> <text>`, `check`, `preview` | a fragment of `changelog.d/`, their check, what the next version brings |
| `logo` | `assets/logo*.png`, `assets/ardoise.ico` and `.project/image.png`, drawn by the toolkit's paint package |
| `notices [--check]` | `THIRD-PARTY-NOTICES` |
| `site build|check|card` | the site |
| `i18n fr [-check]` | `i18n/fr.txt` from the code's texts |

Use `build` or `build debug` for local automation through DevTools.
Release builds omit the debug window and the DevTools endpoint.

`TRAME=<folder>` builds against another checkout of trame.

The flake's package does not read the submodule: it takes the toolkit from the input `trame` of `flake.nix`,
pinned to a commit. A move of the submodule moves the pin too: set the input's url to
`github:sachahjkl/trame/<the submodule's commit>`, then `nix flake lock`. `check` refuses a pin that is not the
submodule's commit. The flake reuses `trame`'s Formula compiler, `trame_native`, and `libghostty-vt` derivations.

## A release

From a clean checkout, run `./build/ardoisetool ship minor`. Use `patch`, `major` or an explicit version for a different increment.
The tool updates the version and changelog, runs the checks and creates a local commit and annotated tag.
Configure Git to sign annotated tags. Verify the signature with `git tag -v vX.Y.Z` before you push.

Push the commit to `master` first. Wait for CI and Apple Silicon to pass on that exact commit.
Then push only the verified tag with `git push origin refs/tags/vX.Y.Z`.
A manual run builds unsigned test packages and never publishes.

The [release workflow](../.github/workflows/release.yml) checks the signed tag and both push runs.
It takes the tested DMG from its own artifact. The signing step uses the repository's `UPDATE_SIGNING_KEY`.
The tool verifies the manifest against the product's public key and the disk image.
The workflow rejects a changed tag, an existing release or a draft for that version.

One GitHub release contains 14 files: three packages and their checksums, two standalone programs,
and three signed manifests with their detached signatures. The Mac updater installs the entire app bundle.

## A change

- Comments and commit messages are in English. Comments say why.
- A change of design changes its intent file in `src/md` in the same commit.
- A change a person sees has its fragment in `changelog.d/`.
