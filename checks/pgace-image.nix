# SPDX-License-Identifier: MIT OR Apache-2.0
# checks/pgace-image.nix
#
# Offline check for the published pgace and pgace-image packages. Builds the image,
# asserts the name/tag and package identity at evaluation time, then unpacks the OCI
# archive and verifies the manifest, config and layers.
#
# This checks the *published* pgace and pgace-image packages (not a stub), that building
# pgace-image forces the pinned upstream fetch and its install check, and that the
# assertions are the carrier-image promises an ACE job pod depends on: manifest tag,
# non-root user, entrypoint, busybox tools in layers.
#
# The check receives the already-built derivations from self.packages.<system> (the caller
# in flake.nix passes them in, exactly as cpgeImage = self.lib.cpgeImage is passed to
# checks/cpge-image.nix). It does NOT re-derive them inside the check via callPackage,
# and it does NOT construct a stub: the point is to test what is published.
{
  pkgs,
  lib ? pkgs.lib,
  pgace,
  pgaceImage,
}:
let
  # Each entry is the assertion label when it fails, or null when it passes. Referencing
  # `results` in the `in` branch below is what forces these checks; a `let`-bound value that
  # nothing references is never evaluated, so a broken name/tag would pass silently.
  #
  # Note: pgace.meta.mainProgram is asserted to be "ace" to guard against the package being
  # renamed or its program changing underneath the image; if meta.mainProgram is absent after
  # evaluation, the assertion fails rather than passing vacuously.
  results = {
    "pgaceImage.imageName" =
      if pgaceImage.imageName == "corbet/pgace" then null else "pgaceImage.imageName";
    "pgaceImage.imageTag" =
      if pgaceImage.imageTag == pgace.version then null else "pgaceImage.imageTag";
    "pgace.pname" = if pgace.pname == "pgace" then null else "pgace.pname";
    "pgace.meta.mainProgram" =
      if pgace.meta.mainProgram == "ace" then null else "pgace.meta.mainProgram";
  };

  failed = lib.filter (x: x != null) (lib.attrValues results);
in
if failed != [ ] then
  throw ''
    nixdb: pgace-image check failed. Failing assertions:
    ${lib.concatMapStringsSep "\n" (f: "  - ${f}") failed}
  ''
else
  pkgs.runCommand "nixdb-pgace-image"
    {
      nativeBuildInputs = [
        pkgs.gnutar
        pkgs.gzip
        pkgs.jq
      ];
      image = pgaceImage;
      pgacePkg = pgace;
      pgaceVersion = pgace.version;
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
        check "RepoTags[0]" "corbet/pgace:''${pgaceVersion}" "$(jq -r '.[0].RepoTags[0]' "$tmpdir/image/manifest.json")"

        echo "== image config =="
        cfg=$(jq -r '.[0].Config' "$tmpdir/image/manifest.json")
        check "config.User" "65534:65534" "$(jq -r '.config.User' "$tmpdir/image/$cfg")"
        entrypoint=$(jq -r '.config.Entrypoint[0]' "$tmpdir/image/$cfg")
        case "$entrypoint" in
          */bin/ace) echo "  ok   Entrypoint ends with /bin/ace: $entrypoint" ;;
          *)
            echo "  FAIL Entrypoint ends with /bin/ace: got '$entrypoint'"
            fail=1
            ;;
        esac
      fi

      echo "== layers carry the binary and busybox tools =="
      layers=$(jq -r '.[0].Layers[]' "$tmpdir/image/manifest.json")
      all=""
      for layer in $layers; do
        all="$all
      $(tar -tf "$tmpdir/image/$layer" 2>/dev/null | sed -e 's|^\./||' -e 's|^nix/store/[^/]*/||' -e 's|^/nix/store/[^/]*/||')"
      done
      for f in bin/ace bin/cp bin/sh; do
        if printf '%s\n' "$all" | grep -qx "$f"; then
          echo "  ok   layer contains $f"
        else
          echo "  FAIL layer contains $f: not found"
          fail=1
        fi
      done

      echo "== package deliverables =="
      if [ ! -x "$pgacePkg/bin/ace" ]; then
        echo "  FAIL $pgacePkg/bin/ace executable: not found or not executable"
        fail=1
      else
        echo "  ok   $pgacePkg/bin/ace executable"
      fi
      if [ ! -f "$pgacePkg/share/licenses/ace/LICENSE" ]; then
        echo "  FAIL $pgacePkg/share/licenses/ace/LICENSE: not found"
        fail=1
      else
        echo "  ok   $pgacePkg/share/licenses/ace/LICENSE present"
      fi

      if [ "$fail" -ne 0 ]; then
        echo "pgace image does not match its promises" >&2
        exit 1
      fi
      echo "pgace-image check passed for corbet/pgace:''${pgaceVersion}" > "$out"
      cat "$out"
    ''
