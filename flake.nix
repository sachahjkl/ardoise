{
  description = "ardoise: a terminal that keeps your shells alive.";

  # The binary cache that the CI fills: nix run and nix develop download what it already built.
  nixConfig = {
    extra-substituters = ["https://cache.froment.software"];
    extra-trusted-public-keys = ["homelab-cache-1:ZaUHSv8slKsAKc9kd0AGI8p1HUjUumfho7ShgUVlnUg="];
  };

  inputs = {
    # The toolkit, at the submodule's commit: a flake fetched from GitHub is a tarball without submodules
    # (gui_toolkit docs/toolbox.md, "The flake's toolkit"; ardoisetool check holds the two equal).
    gui_toolkit = {
      url = "github:sachahjkl/gui_toolkit/676b24d663870a3f8eab69ee713fbacd61661798";
      flake = false;
    };
    nixpkgs.url = "https://flakehub.com/f/NixOS/nixpkgs/0.2605";
    git-hooks = {
      url = "https://flakehub.com/f/cachix/git-hooks.nix/0.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = {
    nixpkgs,
    git-hooks,
    gui_toolkit,
    ...
  }: let
    system = "x86_64-linux";
    pkgs = nixpkgs.legacyPackages.${system};
    inherit (pkgs) lib;

    wgpu = pkgs.fetchurl {
      url = "https://github.com/gfx-rs/wgpu-native/releases/download/v29.0.1.1/wgpu-linux-x86_64-release.zip";
      sha256 = "95a4d90c071005a98d03eab348beaa6b07e16eb00d1dcdb9f8348f75eb97ec5a";
    };

    odin = pkgs.stdenv.mkDerivation {
      pname = "odin";
      version = "dev-2026-11a";
      src = pkgs.fetchurl {
        url = "https://github.com/odin-lang/Odin/releases/download/dev-2026-11a/odin-linux-amd64-dev-2026-11a.tar.gz";
        sha256 = "65c9f6e97d6f8a30930e151f270ce5aeaa98fe8b2ba49fe067394e2af04f7618";
      };
      nativeBuildInputs = [pkgs.makeWrapper pkgs.unzip];
      dontBuild = true;
      dontPatchELF = true;
      installPhase = ''
        mkdir -p $out/lib/odin $out/bin
        cp -r . $out/lib/odin
        dest=$out/lib/odin/vendor/wgpu/lib/wgpu-linux-x86_64-release
        mkdir -p $dest
        unzip -qo ${wgpu} -d $dest
        echo 29.0.1.1 > $dest/VERSION
        makeWrapper $out/lib/odin/odin $out/bin/odin --set-default ODIN_ROOT $out/lib/odin/ --prefix PATH : ${lib.makeBinPath [pkgs.clang pkgs.lld]}
      '';
    };

    # Zig 0.17.0, the release the emulation's build asks for, pinned by SHA-256 as tools/ardoisetool/build.odin pins it
    # (nixpkgs 26.05 has no zig_0_17). Its archive is a static program: it runs as it is.
    zig = pkgs.stdenvNoCC.mkDerivation {
      pname = "zig";
      version = "0.17.0";
      src = pkgs.fetchurl {
        url = "https://ziglang.org/download/0.17.0/zig-x86_64-linux-0.17.0.tar.xz";
        sha256 = "1cbe9df9f27e6b78d14ccbca43b6703a404ef79ef1c463de901d7f088d4e2026";
      };
      dontBuild = true;
      dontPatchELF = true;
      dontStrip = true;
      installPhase = ''
        mkdir -p $out/lib/zig $out/bin
        cp -r . $out/lib/zig
        ln -s $out/lib/zig/zig $out/bin/zig
      '';
    };

    # Ghostty's terminal emulation (libghostty-vt), as tools/ardoisetool/build.odin builds it: the commit of its tag vt-1.0.0.
    ghosttyCommit = "0fa3d577a5614150ff8e2c152de5fb9d5c6d2dec";
    ghosttySrc = pkgs.fetchFromGitHub {
      owner = "ghostty-org";
      repo = "ghostty";
      rev = ghosttyCommit;
      hash = "sha256-XHatB+PU7Os1/inapleBdUThGCAGhRnqT0o0EWpNa3s=";
    };
    # the packages of its build.zig.zon, fetched once (a fixed output): the build makes no request
    ghosttyDeps = pkgs.stdenvNoCC.mkDerivation {
      pname = "ghostty-vt-deps";
      version = "vt-1.0.0";
      src = ghosttySrc;
      nativeBuildInputs = [zig];
      dontConfigure = true;
      dontFixup = true;
      outputHashMode = "recursive";
      outputHashAlgo = "sha256";
      outputHash = "sha256-FCYhIMDe9KNa1Qz2iZ5cfK1U+QwDGt6DdP1Wa3DpiEI=";
      buildPhase = ''
        export SSL_CERT_FILE=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt
        export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
        zig build --fetch=all
      '';
      installPhase = ''
        cp -r "$ZIG_GLOBAL_CACHE_DIR/p" $out
      '';
    };
    libghosttyVt = pkgs.stdenvNoCC.mkDerivation {
      pname = "libghostty-vt";
      version = "1.0.0";
      src = ghosttySrc;
      nativeBuildInputs = [zig];
      dontConfigure = true;
      buildPhase = ''
        runHook preBuild
        export ZIG_GLOBAL_CACHE_DIR="$TMPDIR/zig-cache"
        mkdir -p "$ZIG_GLOBAL_CACHE_DIR"
        cp -r ${ghosttyDeps} "$ZIG_GLOBAL_CACHE_DIR/p"
        chmod -R u+w "$ZIG_GLOBAL_CACHE_DIR"
        # (ReleaseFast: the parser's speed is the terminal's throughput. The target: the ABI of the linker Odin uses)
        zig build -Demit-lib-vt=true -Doptimize=ReleaseFast -Dtarget=x86_64-linux-gnu
        runHook postBuild
      '';
      installPhase = ''
        runHook preInstall
        install -Dm644 zig-out/lib/libghostty-vt.a "$out/lib/libghostty-vt.a"
        runHook postInstall
      '';
    };

    runtime = with pkgs; [
      vulkan-loader
      mesa
      libxkbcommon
      wayland
      libx11
      libxcb
      libxcb-cursor
      fontconfig
      freetype
      dbus
      curl # (gt:http opens libcurl at run time)
    ];

    # APP_VERSION of src/main.odin
    version = let
      line = lib.findFirst (lib.hasPrefix "APP_VERSION ::") "" (lib.splitString "\n" (builtins.readFile ./src/main.odin));
    in
      builtins.head (builtins.match ''APP_VERSION +:: "([^"]+)".*'' line);

    # ardoise, built from this tree as a release is: ardoisetool build release.
    ardoise = pkgs.stdenv.mkDerivation {
      pname = "ardoise";
      inherit version;
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.difference ./. (lib.fileset.unions [(lib.fileset.maybeMissing ./build) (lib.fileset.maybeMissing ./ext/gui_toolkit)]);
      };
      # (the toolkit from its input, where the submodule goes; writable: its build writes the native library there)
      postUnpack = ''
        mkdir -p $sourceRoot/ext
        cp -r ${gui_toolkit} $sourceRoot/ext/gui_toolkit
        chmod -R u+w $sourceRoot/ext/gui_toolkit
      '';
      # the crates of the toolkit's native library (text), vendored: cargo makes no request
      cargoDeps = pkgs.rustPlatform.importCargoLock {lockFile = "${gui_toolkit}/native/gt/Cargo.lock";};

      nativeBuildInputs = [odin pkgs.cargo pkgs.rustc pkgs.clang pkgs.lld pkgs.autoPatchelfHook pkgs.copyDesktopItems];
      buildInputs = [pkgs.fontconfig pkgs.freetype pkgs.stdenv.cc.cc.lib];
      # what it opens with dlopen goes in its RUNPATH; the Vulkan driver is the system's
      runtimeDependencies = runtime;
      # Odin links a foreign library as -l:<absolute path> with -L/, which the purity check of the linker wrapper drops
      NIX_ENFORCE_PURITY = 0;

      configurePhase = ''
        runHook preConfigure
        export HOME="$TMPDIR"
        mkdir -p "$HOME/.cargo"
        cat > "$HOME/.cargo/config.toml" <<EOF
        [source.crates-io]
        replace-with = "vendored-sources"
        [source.vendored-sources]
        directory = "$cargoDeps"
        EOF
        export CARGO_NET_OFFLINE=true
        runHook postConfigure
      '';

      buildPhase = ''
        runHook preBuild
        # libghostty-vt, built above, with the stamp ardoisetool writes: it fetches neither Zig nor Ghostty
        mkdir -p build/vt
        cp ${libghosttyVt}/lib/libghostty-vt.a build/vt/libghostty-vt.a
        echo "${ghosttyCommit} 0.17.0 linux" > build/vt/STAMP
        odin run tools/ardoisetool -collection:gt=ext/gui_toolkit/src -out:build/ardoisetool -- build release
        runHook postBuild
      '';

      desktopItems = [
        (pkgs.makeDesktopItem {
          name = "ardoise";
          desktopName = "Ardoise";
          genericName = "Terminal";
          comment = "Terminal";
          exec = "ardoise";
          icon = "ardoise";
          categories = ["System" "TerminalEmulator"];
          keywords = ["terminal" "shell" "console" "command" "ssh" "session"];
          startupWMClass = "ardoise";
        })
      ];

      installPhase = ''
        runHook preInstall
        install -Dm755 build/ardoise $out/bin/ardoise
        for size in 16 32 64 128 256; do
          install -Dm644 assets/logo_$size.png "$out/share/icons/hicolor/''${size}x''${size}/apps/ardoise.png"
        done
        install -Dm644 -t $out/share/doc/ardoise LICENSE README.md CHANGELOG.md THIRD-PARTY-NOTICES assets/GHOSTTY-LICENSE.txt
        install -Dm644 ext/gui_toolkit/src/lucide/LICENSE.txt $out/share/doc/ardoise/LUCIDE-LICENSE.txt
        runHook postInstall
      '';

      meta = {
        description = "Terminal";
        license = lib.licenses.mit;
        platforms = [system];
        mainProgram = "ardoise";
      };
    };

    preCommitCheck = git-hooks.lib.${system}.run {
      package = pkgs.prek;
      src = ./.;
      hooks = {
        alejandra.enable = true;
        deadnix.enable = true;
        statix.enable = true;
      };
    };
  in {
    packages.${system} = {
      inherit ardoise odin zig libghosttyVt;
      default = ardoise;
    };
    apps.${system}.default = {
      type = "app";
      program = "${ardoise}/bin/ardoise";
    };
    checks.${system} = {
      pre-commit = preCommitCheck;
      inherit ardoise;
    };
    formatter.${system} = pkgs.alejandra;

    devShells.${system}.default = pkgs.mkShell {
      # (cargo and rustc: the toolkit's native library; zig: the emulation's build, the same as ardoisetool fetches)
      packages = [odin zig] ++ (with pkgs; [cargo curl rustc]) ++ preCommitCheck.enabledPackages;
      buildInputs = [pkgs.fontconfig];
      shellHook =
        preCommitCheck.shellHook
        + ''
          export LD_LIBRARY_PATH=${lib.makeLibraryPath runtime}
        '';
    };
  };
}
