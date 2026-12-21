{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  versions,
}:

stdenv.mkDerivation rec {
  pname = "codegraph";
  inherit (versions.cli.codegraph) version;

  # The platform package: a bundled Node runtime plus the compiled app.
  src = fetchurl {
    url = "https://registry.npmjs.org/@colbymchenry/codegraph-linux-x64/-/codegraph-linux-x64-${version}.tgz";
    inherit (versions.cli.codegraph) hash;
  };

  sourceRoot = "package";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ stdenv.cc.cc.lib ];

  dontBuild = true;
  # Stripping can break the bundled Node binary.
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/lib/codegraph" "$out/bin"
    cp -r . "$out/lib/codegraph"

    # Telemetry is on by default upstream.
    makeWrapper "$out/lib/codegraph/bin/codegraph" "$out/bin/codegraph" \
      --set CODEGRAPH_TELEMETRY 0 \
      --set DO_NOT_TRACK 1

    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    HOME="$TMPDIR" "$out/bin/codegraph" --version
  '';

  meta = {
    description = "Local code knowledge graph for coding agents";
    homepage = "https://github.com/colbymchenry/codegraph";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "codegraph";
  };
}
