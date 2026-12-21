# SPDX-License-Identifier: MIT OR Apache-2.0
# Offline check for the parameterized cpge carrier image. Builds the image against a synthetic
# stub cpge derivation, asserts the default and custom name/tag at evaluation time, then unpacks
# the OCI archive and verifies the manifest, config and layers an init container depends on.
{
  pkgs,
  lib ? pkgs.lib,
  cpgeImage,
}:
let
  stubCpge = pkgs.stdenvNoCC.mkDerivation {
    pname = "cpge";
    version = "0.0.0-test";
    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p "$out/bin"
      printf '#!/bin/sh\nexit 0\n' > "$out/bin/cpge"
      chmod +x "$out/bin/cpge"
      runHook postInstall
    '';
  };

  defaultImage = cpgeImage {
    inherit pkgs;
    cpge = stubCpge;
  };

  customImage = cpgeImage {
    inherit pkgs;
    cpge = stubCpge;
    name = "example/cpge";
    tag = "1.2.3";
  };

  assertEq =
    label: expected: actual:
    if actual == expected then
      true
    else
      throw "nixdb cpge-image check: ${label}: expected '${expected}', got '${actual}'";

  assertions = [
    (assertEq "default imageName" "corbet/cpge" defaultImage.imageName)
    (assertEq "default imageTag" "0.0.0-test" defaultImage.imageTag)
    (assertEq "custom imageName" "example/cpge" customImage.imageName)
    (assertEq "custom imageTag" "1.2.3" customImage.imageTag)
  ];

  _ = lib.foldl' (acc: x: acc && x) true assertions;
in
pkgs.runCommand "nixdb-cpge-image"
  {
    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.gzip
      pkgs.jq
    ];
    image = defaultImage;
  }
  ''
    set -euo pipefail

    fail=0
    check() {
      if [ "$2" = "$3" ]; then
        echo "  ok   $1: $3"
      else
        echo "  FAIL $1: expected '$2', got '$3'"
        fail=1
      fi
    }

    tmpdir=$(mktemp -d)
    trap 'rm -rf "$tmpdir"' EXIT
    mkdir -p "$tmpdir/image"
    tar -xf "$image" -C "$tmpdir/image"

    echo "== manifest and repo tag =="
    if [ ! -f "$tmpdir/image/manifest.json" ]; then
      echo "  FAIL manifest.json present: not found"
      fail=1
    else
      echo "  ok   manifest.json present: rendered"
      check "RepoTags[0]" "corbet/cpge:0.0.0-test" "$(jq -r '.[0].RepoTags[0]' "$tmpdir/image/manifest.json")"

      echo "== image config =="
      cfg=$(jq -r '.[0].Config' "$tmpdir/image/manifest.json")
      check "config.User" "65534:65534" "$(jq -r '.config.User' "$tmpdir/image/$cfg")"
      entrypoint=$(jq -r '.config.Entrypoint[0]' "$tmpdir/image/$cfg")
      case "$entrypoint" in
        */bin/cpge) echo "  ok   Entrypoint ends with /bin/cpge: $entrypoint" ;;
        *)
          echo "  FAIL Entrypoint ends with /bin/cpge: got '$entrypoint'"
          fail=1
          ;;
      esac
    fi

    echo "== layers carry the binary and busybox tools =="
    layers=$(jq -r '.[0].Layers[]' "$tmpdir/image/manifest.json")
    all=""
    for layer in $layers; do
      all="$all
    $(tar -tf "$tmpdir/image/$layer" | sed 's|^\./||')"
    done
    for f in bin/cpge bin/cp bin/sh; do
      if printf '%s\n' "$all" | grep -qx "$f"; then
        echo "  ok   layer contains $f"
      else
        echo "  FAIL layer contains $f: not found"
        fail=1
      fi
    done

    if [ "$fail" -ne 0 ]; then
      echo "cpge image does not match its promises" >&2
      exit 1
    fi
    echo "cpge-image check passed for corbet/cpge:0.0.0-test" > "$out"
    cat "$out"
  ''
