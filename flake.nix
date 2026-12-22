{
  description = "leansplice: unified diffs for Lean";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    treefmt-nix.url = "github:numtide/treefmt-nix";
    treefmt-nix.inputs.nixpkgs.follows = "nixpkgs";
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
        in
        {
          treefmt.programs.nixfmt.enable = true;
          devShells.default = pkgs.mkShell {
            packages = [
              config.treefmt.build.wrapper
              lean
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
              lake test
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
