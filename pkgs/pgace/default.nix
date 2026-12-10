# SPDX-License-Identifier: MIT OR Apache-2.0
# pkgs/pgace/default.nix
#
# pgEdge ACE (Active Consistency Engine), the reconcile tool for Spock multi-master Postgres
# clusters: table-diff and table-repair between the nodes of a Spock database. Upstream releases
# a statically linked Go binary (checksum file in the release); this packages that binary,
# pinned by hash, no build step. Bump: change `version`, `hash` and the sha256 in the install
# check together.
{
  lib,
  stdenvNoCC,
  fetchurl,
}:
stdenvNoCC.mkDerivation rec {
  pname = "pgace";
  version = "2.1.1";

  src = fetchurl {
    url = "https://github.com/pgEdge/ace/releases/download/v${version}/ace_Linux_x86_64.tar.gz";
    # sha256 b3eec3f54f33683f310375efa74b68a0d62d32c21be83db60202231b60065a2b = ace_${version}_checksums.txt of the release
    hash = "sha256-s+7D9U8zaD8xA3Xvp0tooNYtMsIb6D22AgIjG2AGWis=";
  };
  sourceRoot = "ace-${version}";

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true; # a static binary: nothing to patch, nothing to strip

  installPhase = ''
    runHook preInstall
    install -Dm755 ace $out/bin/ace
    install -Dm644 LICENSE $out/share/licenses/ace/LICENSE
    runHook postInstall
  '';

  # The binary of the official image ghcr.io/pgedge/ace:v${version}@sha256:782c2386... (/usr/local/bin/ace) has this sha256: the image
  # built from this package carries the same bytes as the official image.
  doInstallCheck = true;
  installCheckPhase = ''
    echo "a6b6b48be5ddb1f8c9b4422b8b9461d1721b6594a0ea10405054696eb0522fb8  $out/bin/ace" | sha256sum -c -
  '';

  meta = {
    description = "pgEdge Active Consistency Engine: table-diff and table-repair for Spock clusters";
    homepage = "https://github.com/pgEdge/ace";
    license = lib.licenses.postgresql;
    platforms = [ "x86_64-linux" ];
    mainProgram = "ace";
  };
}
