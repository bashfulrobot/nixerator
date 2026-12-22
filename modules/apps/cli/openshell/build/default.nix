{
  lib,
  pkgs,
  versions,
  ...
}:
pkgs.stdenv.mkDerivation {
  pname = "openshell";
  inherit (versions.cli.openshell) version;

  # The release asset is a static musl binary, so no autoPatchelf. nixpkgs
  # carries an older openshell (0.0.x); the CLI must match the gateway chart on
  # darkstar (flux/darkstar/openshell in the homelab repo), so the release
  # binary is pinned here instead.
  src = pkgs.fetchurl {
    url = "https://github.com/${versions.cli.openshell.repo}/releases/download/${versions.cli.openshell.tagPrefix}${versions.cli.openshell.version}/openshell-x86_64-unknown-linux-musl.tar.gz";
    inherit (versions.cli.openshell) hash;
  };

  dontBuild = true;

  sourceRoot = ".";

  installPhase = ''
    install -Dm755 openshell $out/bin/openshell
  '';

  meta = with lib; {
    description = "OpenShell - safe, private runtime for autonomous AI agents - https://github.com/ai-openshell/openshell";
    platforms = [ "x86_64-linux" ];
    maintainers = [ ];
  };
}
