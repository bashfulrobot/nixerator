{
  # Centralized version management for pinned software
  # Check for updates: just setup::check-updates
  #
  # Schema fields:
  #   source      - fetch strategy: "github-release", "npm", "github-commit", "sourcehut"
  #   repo        - owner/repo (GitHub/SourceHut) or npm package name
  #   version     - semver tag (github-release, npm, sourcehut) or "unstable-YYYY-MM-DD" (github-commit)
  #   rev         - full commit SHA (github-commit only)
  #   tagPrefix   - string prepended to version in the git tag (e.g. "v", "core@", or "")
  #   hash        - SRI hash of the source archive
  #   vendorHash  - Go module vendor hash (Go packages only)
  #   npmDepsHash - hash of npm dependency tree (npm packages only)
  #   npmPkg      - npm registry package name when it differs from the key
  #   platformHashes - per-platform SRI hashes (e.g. insomnia AppImage vs DMG)
  #   updatePolicy - "manual" excludes the entry from `just setup::update-pkg`
  #                  and `check-updates`. Use it for ANY entry auto-bump cannot
  #                  correctly complete, and say why in a comment above.
  #
  # IMPORTANT: a comment is not a pin. update-pkg reads this file as data, so a
  # "# Pinned to X, do not bump" note above an entry does nothing to stop it.
  # Anything that must not auto-bump needs updatePolicy = "manual". Known cases:
  #   - a deliberate hold on a known-bad upstream release. Set updatePolicy AND
  #     say why; drop both once upstream fixes it, so holds don't outlive their
  #     reason (insomnia was held at 12.5.0 for an EPIPE crash until 13.0.2).
  #   - prerelease/nightly channels: update-pkg follows GitHub
  #     /releases/latest, which only ever returns stable      e.g. brave-origin
  #   - URLs built from fields update-pkg doesn't track       e.g. salesforce-cli
  #     (shortRev)
  #   - npm packages with a vendored package-lock.json, since
  #     the lock + npmDepsHash must be regenerated together   e.g. todoist-cli,
  #                                                                skillfish
  #   - archived modules that nothing imports/builds          e.g. graymatter
  #   - artifacts hosted off-GitHub whose naming can drift
  #     independently of the release tag                      e.g. kotlin-lsp

  cli = {
    agent-scan = {
      source = "github-release";
      repo = "snyk/agent-scan";
      version = "0.7.0";
      tagPrefix = "v";
      platformHashes = {
        x86_64-linux = "sha256-6wW9IwGloJ2QCxf1l9HSbQAYJXdej5RW+yx/UOZuy9A=";
        aarch64-darwin = "sha256-c+/P96PgLrfViFLIqnOb/xllq1X20t+O0sfWfovfoEE=";
        x86_64-darwin = "sha256-6cDjy1xt/zibpDhv7ElKOWUNcDKkYOfzco4ktKsVE+k=";
      };
    };

    amber = {
      source = "github-release";
      repo = "dalance/amber";
      version = "0.6.1";
      tagPrefix = "v";
      hash = "sha256-/PgoqEnmAawgQCcJ759sRwApWlO2qpAHj/bKYGsn+qk=";
    };

    meetsum = {
      source = "github-release";
      repo = "bashfulrobot/meetsum";
      version = "0.9.0";
      tagPrefix = "v";
      hash = "sha256-dbQ4ypYrGr0vyA67fcD+pSHHSVEAKNitdzKOM6hig2U=";
    };

    # Local code index for kg:kong-research. donkeykong's Npmfile pins the same
    # version for the Mac, so bump both together. Manual: hosted on npm, and it
    # reads private source.
    codegraph = {
      source = "npm";
      npmPkg = "@colbymchenry/codegraph-linux-x64";
      version = "1.6.7";
      updatePolicy = "manual";
      hash = "sha512-9ar7iSDcTwvPCXzB2UYRfsZ+i+sLSsQ5P03PzXsxZKAekHSfGcHTI+j9fVKdQkKzOh6y7ZUxRnCQtADcLoHn5A==";
    };

    gws = {
      source = "github-release";
      repo = "googleworkspace/cli";
      version = "0.22.5";
      tagPrefix = "v";
      hash = "sha256-3njs29LxqEzKAGOn7LxEAkD8FLbrzLsX9GRreSqMXB8=";
    };

    # Kong's declarative Konnect CLI. Release asset is kongctl_linux_amd64.zip
    # (a static Go binary, so no autoPatchelf). Not in nixpkgs.
    kongctl = {
      source = "github-release";
      repo = "Kong/kongctl";
      version = "1.29.0";
      tagPrefix = "v";
      hash = "sha256-vL0rA/+9gonLGqCwyCETtnB+lHW+VAWHPipKyaVbYBA=";
    };

    # OpenShell CLI, the client for the OpenShell gateway on darkstar (homelab
    # repo, flux/darkstar/openshell). Keep this equal to the gateway chart's
    # appVersion: client and gateway are both v0.x with no compatibility promise.
    # Asset is openshell-x86_64-unknown-linux-musl.tar.gz (static, no autoPatchelf).
    # nixpkgs has an older 0.0.x, so the release binary is pinned instead.
    # updatePolicy = "manual": update-pkg does not know the asset name; bump
    # version + hash by hand (nix store prefetch-file <url>).
    openshell = {
      source = "github-release";
      repo = "ai-openshell/openshell";
      version = "0.1.13";
      tagPrefix = "v";
      hash = "sha256-fs++47nyAUZzul7+isO+nXAtGwML3/mVc7vykUjZwm0=";
      updatePolicy = "manual";
    };

    # Insomnia CLI. Same repo and core@ tags as the GUI app; asset is
    # inso-linux-x64-<version>.tar.xz (a vercel/pkg binary, wrapped in an FHS env).
    # updatePolicy = "manual": update-pkg does not know the asset name; bump
    # version + hash by hand (nix store prefetch-file <url>).
    inso = {
      source = "github-release";
      repo = "Kong/insomnia";
      version = "13.5.0";
      tagPrefix = "core@";
      updatePolicy = "manual";
      hash = "sha256-CNWNMLf+BG/2pB9gus4wjfcaJTLhk8WhZdxFV/yl1eI=";
    };

    # Context-compression CLI (headroomlabs-ai/headroom), consumed by the
    # claude-code module's cfg/headroom.nix. Ships only as a PyPI package
    # (`headroom-ai`) with heavy optional ML extras -- there is no nixpkgs
    # derivation and no github-release asset to prefetch, so `source` is
    # informational only. updatePolicy=manual because neither update-pkg nor
    # check-pkg-updates has a "pypi" fetch strategy; bump by hand after
    # checking https://pypi.org/pypi/headroom-ai/json for the latest version.
    headroom = {
      source = "pypi";
      package = "headroom-ai";
      updatePolicy = "manual";
      version = "0.33.0";
    };

    # updatePolicy=manual: the asset URL embeds `shortRev`, a per-release build id
    # (sf-v<version>-<shortRev>-linux-x64.tar.xz). update-pkg has no concept of
    # shortRev, so it bumps `version` alone and leaves shortRev pointing at the
    # previous release, producing a 404. Bump this by hand: read the real asset
    # name off the GitHub release and update version + shortRev together.
    salesforce-cli = {
      source = "github-release";
      repo = "salesforcecli/cli";
      updatePolicy = "manual";
      version = "2.145.0";
      tagPrefix = "";
      shortRev = "e380bec";
      hash = "sha256-5CJX6rmCMatYIDavUdpupEdQiXEaoH//tfPHuRwmAm0=";
    };

    # Notes system (modules/apps/cli/notes). Both are Rust source builds absent
    # from nixpkgs. After a version bump, set cargoHash to lib.fakeHash, build,
    # and paste the hash from the mismatch error. updatePolicy=manual because
    # update-pkg does not refresh cargoHash.
    markless = {
      source = "github-release";
      repo = "jvanderberg/markless";
      updatePolicy = "manual";
      version = "0.9.29";
      tagPrefix = "v";
      hash = "sha256-orjJ++948WEJ031c5Dcvmfyqw2JMRJRjoBsGU+A+B4w=";
      cargoHash = "sha256-kMMglmIsc3HkCx24Zir3NtZitwrxYwa7FgLgAZ2/ffo=";
    };

    weave = {
      source = "github-release";
      repo = "matze/weave";
      updatePolicy = "manual";
      version = "0.4.0";
      tagPrefix = "v";
      hash = "sha256-8Ecsc+GBQx/M9ytSpOYNleGfNVVVCjrCcBibhGgSNcY=";
      cargoHash = "sha256-g5QM4EJUc79f2nXrKbNk7yeffRoEpOym2asqX5et1yQ=";
    };

    cpx = {
      source = "github-release";
      repo = "11happy/cpx";
      version = "0.2.1";
      tagPrefix = "v";
      hash = "sha256-xZW1zyiSXSt4Hqd4KAOLIwIIt0ibEeW/fk6ogRz+f/s=";
    };

    # Flux Operator MCP server -- ships as a GoReleaser binary in the
    # flux-operator releases (asset flux-operator-mcp_<version>_linux_amd64.tar.gz),
    # not in nixpkgs. Consumed by the claude-code module's flux-operator-mcp build.
    flux-operator-mcp = {
      source = "github-release";
      repo = "controlplaneio-fluxcd/flux-operator";
      version = "0.63.0";
      tagPrefix = "v";
      hash = "sha256-cV02sitbFPBXMzI3x9SxjxW6EdU6Wr53U/UcYmkfuaQ=";
    };

    kubernetes-mcp-server = {
      source = "npm";
      repo = "containers/kubernetes-mcp-server";
      version = "0.1.3";
      hash = "sha256-lhnJo/5QU+KD3spMoOjlE7HfIduQkqLvE8hb87I0WS8=";
      npmPkg = "kubernetes-mcp-server-linux-amd64";
    };

    lswt = {
      source = "sourcehut";
      repo = "~leon_plickat/lswt";
      version = "2.0.0";
      tagPrefix = "v";
      hash = "sha256-8jP6I2zsDt57STtuq4F9mcsckrjvaCE5lavqKTjhNT0=";
    };

    sheets = {
      source = "github-release";
      repo = "maaslalani/sheets";
      version = "0.3.0";
      tagPrefix = "v";
      hash = "sha256-xDu+jbWH7ubXC6ImvkRVgPI0OHAaUQ60sELDJN8hY1M=";
      vendorHash = "sha256-X7bfALH9mM15HP6SM60CFIG1rm4Ma6LEh2p7z5LNW64=";
    };

    hop = {
      source = "github-release";
      repo = "abhayarya1709/agent-hop";
      version = "0.1.0";
      tagPrefix = "v";
      hash = "sha256-lUXRw7X8gxIhkYVC14p/oOO0w4saz4MB1ysN5Zac7sw=";
    };

    jwtx = {
      source = "github-release";
      repo = "gurleensethi/jwtx";
      version = "0.5.0";
      tagPrefix = "";
      hash = "sha256-DtgZRrF5s0SMEZnMYp5a8zkDptYbB6h0ihuP8PpGgWY=";
      vendorHash = "sha256-/6DyRRvfyShQUSFmpmuSxrd1bhBh6Km8kaMutA4xrH4=";
    };

    # The hold at 262.2310.0 is over: that build was deleted from the CDN
    # (download-cdn.jetbrains.com/kotlin-lsp/262.2310.0/... now 404s), which
    # broke every `nixos-rebuild` that evaluates helix/opencode. Upstream's
    # "Standalone Kotlin LSP Archive" moved to
    # download.jetbrains.com/language-server/kotlin-server/<v>/kotlin-server-<v>.tar.gz
    # and the Linux-x64 tarball is published again (verified 200 for
    # 262.9593.0, 263.4702.0 and 263.6379.0), so build/default.nix now fetches
    # that URL. The tarball's layout also changed: `jbr/` replaced `jre/`,
    # `native/` is gone, and the entrypoint is the native launcher
    # `bin/intellij-server` instead of a hand-built `java -cp` command line.
    # updatePolicy stays manual because the version comes from GitHub releases
    # while the artifact comes from the CDN, and upstream has renamed that
    # artifact twice; confirm the tarball exists before bumping.
    kotlin-lsp = {
      source = "github-release";
      repo = "Kotlin/kotlin-lsp";
      updatePolicy = "manual";
      version = "263.6379.0";
      tagPrefix = "kotlin-lsp/v";
      hash = "sha256-q4ykRV3C/F/hok2yvMxGwQQlTSxGUVXEJR7mXfjz98w=";
    };

    gurk = {
      source = "github-release";
      repo = "boxdot/gurk-rs";
      version = "0.10.2";
      tagPrefix = "v";
      hash = "sha256-sPkyvszoeR8t1JmbxjM5Xrho0dM8tgAEcOfzWmxWlPI=";
    };

    "iso-topology" = {
      source = "github-release";
      repo = "bashfulrobot/iso-topology"; # fork of MarkovWangRR/iso-topology; audited at v0.15.0
      version = "0.15.0";
      tagPrefix = "v";
      hash = "sha256-nOn144kK6iFvuDOzTGhaX5p5YRHTO2NWFD6xRk1UDW0=";
      vendorHash = "sha256-V/8PjfqwofxIXY89reSu3sY3UAMOxApzYCwqCwYMxh8=";
    };

    # graymatter now lives in modules/archive/, which modules/default.nix excludes
    # from auto-import, so nothing builds it and a cleared hash here can never be
    # resolved by a rebuild. update-pkg has no notion of archived modules and will
    # keep offering the bump; leave this entry pinned to its last-built values.
    graymatter = {
      source = "github-release";
      repo = "angelnicolasc/graymatter";
      updatePolicy = "manual";
      version = "0.5.1";
      tagPrefix = "v";
      hash = "sha256-DCi5T2OpYb2sQiQB3b3BXtN8CMKaZdab0BFweeuez08=";
      vendorHash = "sha256-BLw8PXM3D+1Go/pPnJRaqXAc3wgyLI71LFmOtQYUol0=";
    };

    skillfish = {
      source = "npm";
      repo = "knoxgraeme/skillfish";
      npmPkg = "skillfish";
      # updatePolicy=manual: build/package-lock.json is vendored (the published
      # npm tarball ships none -- see the regeneration note in
      # modules/apps/cli/skillfish/build/default.nix), and update-pkg does not
      # regenerate vendored locks; it only warns (extras/scripts/update-pkg.bash
      # lines 222 and 231). Auto-bumping would leave the lock on the old version
      # and `npm ci` would reject the mismatch. Same hazard as todoist-cli.
      updatePolicy = "manual";
      version = "1.0.38";
      hash = "sha256-oe1j2O5a2hF6Q8oP5RLnx0kDwew/AHnMJMIcfVgc+Oo=";
      npmDepsHash = "sha256-P3J4+OiMaucsNjCaWtMTc8zlGT4fA+ItFy/D6RhBWJ0=";
    };

    todoist-cli = {
      source = "npm";
      repo = "Doist/todoist-cli";
      npmPkg = "@doist/todoist-cli";
      # updatePolicy=manual: build/package-lock.json is vendored (the published
      # npm tarball ships none), and update-pkg does not regenerate vendored
      # locks. A version bump here is never just a version bump -- see the
      # regeneration recipe in build/default.nix. Auto-bumping would leave the
      # lock behind and `npm ci` would reject the mismatch.
      updatePolicy = "manual";
      version = "3.0.0";
      hash = "sha256-zbnaRInpMsKKQkQOAUnzSTki4BGR6htZ/7mP0/OEbX4=";
      npmDepsHash = "sha256-B0okAgIvprmXiejL3KOBEw1sBtTUwt8NpGYs76g1wT0=";
    };

    yaml-schema-router = {
      source = "github-release";
      repo = "tepea-code/yaml-schema-router";
      version = "0.2.0";
      tagPrefix = "v";
      # Source build via buildGoModule; `hash` is the GitHub source archive
      # for the tag. Upstream has no external Go deps (pure stdlib), so
      # vendorHash is null.
      hash = "sha256-GFe5NPW8nxv+bQsG5G26WCf2Z6qrW1WAZBMWFZD8MFI=";
      vendorHash = null;
    };
    # walkr intentionally has no entry here: it's consumed as a flake input
    # (see flake.nix), not built via versions.nix + fetchFromGitHub. It ships
    # its own flake with an overlay, so the package and the
    # walkr-author/walkr-tutorial-author skills all pin off flake.lock.

  };

  gui = {
    # Claude desktop app (Electron). Anthropic ships it only as a Debian .deb
    # from their apt repo; nixpkgs has no derivation, so the build
    # (modules/apps/gui/claude-desktop/build) unpacks the .deb and patchelfs
    # the bundled Electron (slack-style). The `apt` source type teaches the
    # update tooling to read the apt Packages index and prefetch from the pool.
    # `aptRepo` + `package` are the single source of truth for the .deb URL,
    # consumed by both the build and scripts/{check,update}-pkg.
    claude-desktop = {
      source = "apt";
      aptRepo = "https://downloads.claude.ai/claude-desktop/apt/stable";
      package = "claude-desktop";
      version = "1.52386.6";
      hash = "sha256-LoOnbG7ZGHZxv+gGZPxtWYQBcfSiqB9AhmLIeaZ/Tgo=";
    };

    comics-downloader = {
      source = "github-release";
      repo = "Girbons/comics-downloader";
      version = "0.33.9";
      tagPrefix = "v";
      hash = "sha256-/Y7m7D7l2j42eErkD5+YNw01w/hJ3k3K4JEDKmCPw0w=";
      vendorHash = "sha256-aVDe+SFszKQPXeOdkh9l7iO0yfdIcVQp+rXqkDUY92U=";
    };

    insomnia = {
      source = "github-release";
      repo = "Kong/insomnia";
      # Was pinned to 12.5.0 because 12.6.0 shipped a main-process logger that
      # crashed on `write EPIPE` when stdout had no live reader (desktop-file
      # launch). 13.0.2 fixes it, so the pin is lifted and this tracks latest
      # again. No updatePolicy: nothing structural stops auto-bump here.
      version = "13.4.0";
      tagPrefix = "core@";
      platformHashes = {
        x86_64-linux = "sha256-qij2kWs7ZYKMt7J6hmUv2mCQqY/EbslH2Q+Q7xjWSXw=";
        aarch64-darwin = "sha256-c+/P96PgLrfViFLIqnOb/xllq1X20t+O0sfWfovfoEE="; # placeholder -- no darwin builds currently used
        x86_64-darwin = "sha256-6cDjy1xt/zibpDhv7ElKOWUNcDKkYOfzco4ktKsVE+k="; # placeholder -- no darwin builds currently used
      };
    };

    # Insomnia 13 -- runs side-by-side with the pinned 12.x stable above.
    # Promoted from the 13.0.0-beta.0 prerelease once 13.0.0 went GA
    # (2026-06-16); kept as a distinct `insomnia-beta` binary with its own
    # ~/.config/insomnia-beta data dir so existing v13 data and the
    # side-by-side workflow are preserved.
    # updatePolicy = "manual": auto-bump can't track this entry independently of
    # stable (same repo). Bump by hand: set version, clear platformHashes, rebuild.
    insomnia-beta = {
      source = "github-release";
      repo = "Kong/insomnia";
      version = "13.0.0";
      tagPrefix = "core@";
      updatePolicy = "manual";
      platformHashes = {
        x86_64-linux = "sha256-PlcKBQnkmgU/SsLRKX7ohrGHm7B4hK9FMkplwlbFolI=";
        aarch64-darwin = "sha256-c+/P96PgLrfViFLIqnOb/xllq1X20t+O0sfWfovfoEE="; # placeholder -- no darwin builds currently used
        x86_64-darwin = "sha256-6cDjy1xt/zibpDhv7ElKOWUNcDKkYOfzco4ktKsVE+k="; # placeholder -- no darwin builds currently used
      };
    };

    helium = {
      source = "github-release";
      repo = "imputnet/helium-linux";
      version = "0.22.2.1";
      tagPrefix = "";
      hash = "sha256-8JDIESU/1ovH64lLmCoL4iHRcB937UtT9hRkma+LrgQ=";
    };

    orca = {
      source = "github-release";
      repo = "stablyai/orca";
      version = "1.4.269";
      tagPrefix = "v";
      hash = "sha256-9/9anNIBwjD9pwCcYr2v7QwEobPmmZwdR9FjS0yua6k=";
    };

    # Brave Origin — minimalist standalone Brave. Only the nightly channel
    # ships Linux artifacts. Asset: brave-origin-nightly-<version>-linux-amd64.zip
    # under release tag v<version>. The package build (modules/apps/gui/
    # brave-origin/build) consumes this entry.
    # NOTE: `update-pkg` follows GitHub's "latest release", which is the STABLE
    # channel (v1.92.140 at time of writing). This package tracks NIGHTLY, and
    # its build hardcodes a `nightly` infix in the asset name, so a stable
    # version both goes backwards (nightly 1.94.x leads stable 1.92.x) and 404s
    # on fetch. Keep this pinned to a nightly tag and re-check it by hand after
    # running update-pkg. Stable now does ship Linux zips, so migrating this off
    # nightly is possible, but it needs the asset name in build/default.nix
    # changed too; that is a deliberate choice, not an auto-update.
    brave-origin = {
      source = "github-release";
      repo = "brave/brave-browser";
      updatePolicy = "manual";
      version = "1.94.77";
      tagPrefix = "v";
      hash = "sha256-SIpt34JFvvXo+joxKZzu7V1CktrAqUuRmI/0UjnueKA=";
    };
  };

  server = {
    # NanoClaw host (modules/server/nanoclaw/build), consumed by server.nanoclaw
    # on srv. updatePolicy=manual: build/skills.patch edits package.json and
    # pnpm-lock.yaml (the /add-onecli and /add-slack skills' dependencies), so
    # a version bump must rebase that patch and refresh BOTH hashes; update-pkg can
    # do neither. Upstream's in-repo CLAUDE.md also warns that major versions
    # are breaking rewrites -- read CHANGELOG.md before bumping.
    nanoclaw = {
      # Tracks published releases (upstream's `stable` channel), not main.
      source = "github-release";
      repo = "nanocoai/nanoclaw";
      updatePolicy = "manual";
      version = "2026.10.0";
      tagPrefix = "v";
      hash = "sha256-bP4SkT8Gf5ZEa/P49hHeDul2ZC9wdvMowTRJUf6uRe8=";
      pnpmDepsHash = "sha256-8YlOuHyIZJqX3AzO+zbCyuOPYzMnaSNdp02YH0AnlVk=";
    };

    # Upstream's long-lived `channels` branch, source of the Slack adapter
    # files the /add-slack skill copies (see nanoclaw/build/default.nix).
    # Manual for the same reason: a bump must be re-checked against the
    # pinned core rev above (the adapter compiles against core APIs).
    nanoclaw-channels = {
      source = "github-commit";
      repo = "nanocoai/nanoclaw";
      updatePolicy = "manual";
      version = "unstable-2026-10-11";
      rev = "d2407fe3b4e30db69779567d945e72ee1b078028";
      hash = "sha256-jYrCUrw0kY1P/VvXlHvC7Ydp+opLgWpcCQJYO1euNFg=";
    };
  };

  fish-plugins = {
    zoxide-fish = {
      source = "github-release";
      repo = "icezyclon/zoxide.fish";
      version = "3.0";
      tagPrefix = "";
      hash = "sha256-OjrX0d8VjDMxiI5JlJPyu/scTs/fS/f5ehVyhAA/KDM=";
    };
  };
}
