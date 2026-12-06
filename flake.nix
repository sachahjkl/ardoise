{
  description = "ardoise: a terminal that keeps your shells alive.";

  # The binary cache that the CI fills: nix run and nix develop download what it already built.
  nixConfig = {
    extra-substituters = ["https://cache.froment.software"];
    extra-trusted-public-keys = ["homelab-cache-1:ZaUHSv8slKsAKc9kd0AGI8p1HUjUumfho7ShgUVlnUg="];
  };

  inputs = {
    # The toolkit, at the submodule's commit: a flake fetched from GitHub is a tarball without submodules
    # (gui_toolkit docs/toolbox.md, "The flake's toolkit"; ardoisetool check holds the two equal). Keeping it as a
    # flake lets us reuse its prebuilt `formula` and `native` (libtrame_native.a + libghostty-vt.a) derivations
    # directly from https://cache.froment.software.
    gui_toolkit = {
      url = "github:sachahjkl/trame/7e015d13ec38b4b402ef8a7a60d50c25f6a52d08";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.git-hooks.follows = "git-hooks";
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

    inherit (gui_toolkit.packages.${system}) formula vt;
    trameNative = gui_toolkit.packages.${system}.native;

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
      curl # (trame:http opens libcurl at run time)
    ];

    # APP_VERSION of src/main.fm
    version = let
      line = lib.findFirst (lib.hasPrefix "APP_VERSION ::") "" (lib.splitString "\n" (builtins.readFile ./src/main.fm));
    in
      builtins.head (builtins.match ''APP_VERSION +:: "([^"]+)".*'' line);

    # ardoise, built from this tree as a release is: ardoisetool build release.
    ardoise = pkgs.stdenv.mkDerivation {
      pname = "ardoise";
      inherit version;
      src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.difference (lib.fileset.unions [
          ./src
          ./tools
          ./assets
          ./i18n
          ./docs/configuration.md
          ./LICENSE
          ./README.md
          ./CHANGELOG.md
          ./THIRD-PARTY-NOTICES
          ./flake.nix
        ]) (lib.fileset.maybeMissing ./src/md);
      };
      # (the toolkit from its input, where the submodule goes; trame build_native reuses TRAME_NATIVE_PREBUILT directly)
      postUnpack = ''
        mkdir -p $sourceRoot/ext
        cp -r ${gui_toolkit} $sourceRoot/ext/gui_toolkit
        chmod -R u+w $sourceRoot/ext/gui_toolkit
      '';

      TRAME_NATIVE_PREBUILT = trameNative;

      nativeBuildInputs = [formula pkgs.clang pkgs.lld pkgs.autoPatchelfHook pkgs.copyDesktopItems];
      buildInputs = [pkgs.fontconfig pkgs.freetype pkgs.stdenv.cc.cc.lib];
      # what it opens with dlopen goes in its RUNPATH; the Vulkan driver is the system's
      runtimeDependencies = runtime;
      NIX_ENFORCE_PURITY = 0;

      buildPhase = ''
        runHook preBuild
        mkdir -p build
        formula build --emit-obj \
          --collection trame=ext/gui_toolkit/src \
          --collection vendor=ext/gui_toolkit/vendor \
          tools/ardoisetool -o build/ardoisetool.o
        cc -no-pie build/ardoisetool.o -lm -ldl -lpthread -o build/ardoisetool
        rm -f build/ardoisetool.o
        ./build/ardoisetool build release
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
      inherit ardoise formula vt;
      trame-native = trameNative;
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
      # (cargo: metadata only for ardoisetool notices --check; libwebp: cwebp for site build;
      # trame_native and libghostty-vt come prebuilt from gui_toolkit)
      packages = [formula] ++ (with pkgs; [clang lld cargo curl libwebp]) ++ preCommitCheck.enabledPackages;
      buildInputs = [pkgs.fontconfig];
      shellHook =
        preCommitCheck.shellHook
        + ''
          export TRAME_NATIVE_PREBUILT=${trameNative}
          export LD_LIBRARY_PATH=${lib.makeLibraryPath runtime}
          export XDG_DATA_DIRS="${pkgs.mesa}/share''${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}"
          export TRAME_TEST_LAVAPIPE=${pkgs.mesa}/share/vulkan/icd.d/lvp_icd.x86_64.json
        '';
    };
  };
}
