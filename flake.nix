{
  description = "leansplice: unified diffs for Lean";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
    leankeel = {
      url = "github:conao3/rust-leankeel/7845e1803c728102ff831cdf520a1d07ae387312";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
      # Only the development shell of leankeel uses leanfran.
      inputs.leanfran.follows = "";
    };
  };

  outputs =
    inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ inputs.treefmt-nix.flakeModule ];
      systems = [
        "x86_64-linux"
        "aarch64-darwin"
      ];
      perSystem =
        {
          config,
          pkgs,
          system,
          ...
        }:
        let
          rawToolchain = pkgs.lib.strings.trim (builtins.readFile ./lean-toolchain);
          toolchainPrefix = "leanprover/lean4:v";
          version =
            if pkgs.lib.hasPrefix toolchainPrefix rawToolchain then
              pkgs.lib.removePrefix toolchainPrefix rawToolchain
            else
              throw "flake.nix: expected lean-toolchain to start with '${toolchainPrefix}', got '${rawToolchain}'";
          releases = {
            "4.37.1" = {
              x86_64-linux = {
                platform = "linux";
                sha256 = "dd354d8f12414de3ca9c53290c70c38f4272bd6d6c9b659da24fd3438873bea1";
              };
              aarch64-darwin = {
                platform = "darwin_aarch64";
                sha256 = "0df6123af7fc756bd9f5688afebf700f1bf6412d997e581b27e341afb45c8a75";
              };
            };
          };
          release =
            releases.${version}.${system}
              or (throw "flake.nix: missing Lean ${version} release archive hash for ${system}");
          lean = pkgs.stdenv.mkDerivation {
            pname = "lean4";
            inherit version;
            src = pkgs.fetchurl {
              url = "https://github.com/leanprover/lean4/releases/download/v${version}/lean-${version}-${release.platform}.tar.zst";
              inherit (release) sha256;
            };
            nativeBuildInputs = [
              pkgs.zstd
            ]
            ++ pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.autoPatchelfHook;
            buildInputs = pkgs.lib.optional pkgs.stdenv.hostPlatform.isLinux pkgs.stdenv.cc.cc.lib;
            dontBuild = true;
            dontStrip = true;
            installPhase = ''
              mkdir -p "$out"
              cp -r bin include lib share src "$out/"
            '';
          };
          # leankeel elaborates sources with the Lean version that its adapter is built with.
          leankeelAdapter = inputs.leankeel.packages.${system}.adapter.overrideAttrs {
            nativeBuildInputs = [
              lean
              pkgs.makeWrapper
            ];
            LEAN_CC = "${pkgs.stdenv.cc}/bin/cc";
            # Lean implements the generated `ctorIdx` of each inductive type with `implemented_by`.
            postPatch = ''
              substituteInPlace Main.lean --replace-fail \
                'if rules.contains "leankeel.implementedBy" then' \
                'if rules.contains "leankeel.implementedBy" && (isCtorIdxCore? env name).isNone then'
            '';
            installPhase = ''
              install -Dm755 .lake/build/bin/leankeel-adapter "$out/bin/leankeel-adapter"
              wrapProgram "$out/bin/leankeel-adapter" --set LEAN_SYSROOT ${lean}
            '';
          };
          leankeel = inputs.leankeel.packages.${system}.default.overrideAttrs {
            # The tests of leankeel expect the messages of its own Lean version.
            doCheck = false;
            LEANKEEL_ADAPTER = "${leankeelAdapter}/bin/leankeel-adapter";
            postInstall = ''
              wrapProgram "$out/bin/leankeel" \
                --set LEANKEEL_ADAPTER ${leankeelAdapter}/bin/leankeel-adapter \
                --prefix PATH : ${pkgs.lib.makeBinPath [ lean ]}
            '';
          };
        in
        {
          treefmt.programs.nixfmt.enable = true;
          devShells.default = pkgs.mkShell {
            packages = [
              config.treefmt.build.wrapper
              lean
              leankeel
              pkgs.git
              pkgs.gnumake
            ];
            LEAN_CC = "${pkgs.stdenv.cc}/bin/cc";
          };
          packages.default = pkgs.stdenv.mkDerivation {
            pname = "leansplice";
            inherit (builtins.fromTOML (builtins.readFile ./lakefile.toml)) version;
            src = pkgs.lib.fileset.toSource {
              root = ./.;
              fileset = pkgs.lib.fileset.unions [
                ./lakefile.toml
                ./lake-manifest.json
                ./lean-toolchain
                ./Leansplice.lean
                ./Leansplice
                ./Main.lean
                ./Tests.lean
                ./LICENSE
              ];
            };
            nativeBuildInputs = [ lean ];
            LEAN_CC = "${pkgs.stdenv.cc}/bin/cc";
            buildPhase = ''
              runHook preBuild
              lake build --wfail
              runHook postBuild
            '';
            doCheck = true;
            checkPhase = ''
              runHook preCheck
              lake build --wfail tests
              .lake/build/bin/tests
              runHook postCheck
            '';
            installPhase = ''
              runHook preInstall
              install -Dm755 .lake/build/bin/leansplice "$out/bin/leansplice"
              install -Dm644 LICENSE "$out/share/licenses/leansplice/LICENSE"
              runHook postInstall
            '';
            doInstallCheck = true;
            installCheckPhase = ''
              runHook preInstallCheck
              "$out/bin/leansplice" --help >/dev/null
              runHook postInstallCheck
            '';
            meta = {
              description = "Unified diff parse, render, strict apply, and diff generation for Lean 4";
              homepage = "https://github.com/conao3/lean-leansplice";
              license = pkgs.lib.licenses.asl20;
              mainProgram = "leansplice";
              platforms = [
                "x86_64-linux"
                "aarch64-darwin"
              ];
            };
          };
        };
    };
}
