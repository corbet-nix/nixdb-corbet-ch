# SPDX-License-Identifier: MIT OR Apache-2.0
# Offline check for the parameterized cpge carrier image. Builds the image against a synthetic
# stub cpge derivation, asserts the default and custom name/tag at evaluation time, then unpacks
# both OCI archives and verifies the manifest, config and layers an init container depends on.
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

  # Each entry is the assertion label when it fails, or null when it passes. Referencing
  # `results` in the `in` branch below is what forces these checks; a `let`-bound value that
  # nothing references is never evaluated, so a broken name/tag would pass silently.
  results = {
    "default imageName" = if defaultImage.imageName == "corbet/cpge" then null else "default imageName";
    "default imageTag" = if defaultImage.imageTag == "0.0.0-test" then null else "default imageTag";
    "custom imageName" = if customImage.imageName == "example/cpge" then null else "custom imageName";
    "custom imageTag" = if customImage.imageTag == "1.2.3" then null else "custom imageTag";
  };

  failed = lib.filter (x: x != null) (lib.attrValues results);
in
if failed != [ ] then
  throw ''
    nixdb: cpge-image check failed. Failing assertions:
    ${lib.concatMapStringsSep "\n" (f: "  - ${f}") failed}
  ''
else
  pkgs.runCommand "nixdb-cpge-image"
    {
      nativeBuildInputs = [
        pkgs.gnutar
        pkgs.gzip
        pkgs.jq
      ];
      image = defaultImage;
      customImage = customImage;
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

      echo "== custom name/tag image =="
      mkdir -p "$tmpdir/custom"
      tar -xf "$customImage" -C "$tmpdir/custom"
      check "custom RepoTags[0]" "example/cpge:1.2.3" "$(jq -r '.[0].RepoTags[0]' "$tmpdir/custom/manifest.json")"

      if [ "$fail" -ne 0 ]; then
        echo "cpge image does not match its promises" >&2
        exit 1
      fi
      echo "cpge-image check passed for corbet/cpge:0.0.0-test and example/cpge:1.2.3" > "$out"
      cat "$out"
    ''
