{
  lib,
  pkgs,
  versions,
  ...
}:
let
  inherit (versions.cli.inso) version;

  # The release asset is a vercel/pkg binary: the JS payload is appended to the
  # ELF, so patchelf/autoPatchelfHook corrupts it ("SyntaxError ... bootstrap.js").
  # Install it untouched and run it inside an FHS env that supplies libstdc++.
  unwrapped = pkgs.stdenv.mkDerivation {
    pname = "inso-unwrapped";
    inherit version;

    src = pkgs.fetchurl {
      url = "https://github.com/${versions.cli.inso.repo}/releases/download/${versions.cli.inso.tagPrefix}${version}/inso-linux-x64-${version}.tar.xz";
      inherit (versions.cli.inso) hash;
    };

    sourceRoot = ".";
    dontBuild = true;
    dontStrip = true;
    dontFixup = true;

    installPhase = ''
      install -Dm755 inso $out/bin/inso
    '';
  };
in
pkgs.buildFHSEnv {
  name = "inso";
  targetPkgs = p: [
    p.stdenv.cc.cc.lib
    unwrapped
  ];
  runScript = "${unwrapped}/bin/inso";

  meta = with lib; {
    description = "inso - Insomnia CLI (test, lint, export) - https://github.com/Kong/insomnia";
    platforms = [ "x86_64-linux" ];
    mainProgram = "inso";
    maintainers = [ ];
  };
}
