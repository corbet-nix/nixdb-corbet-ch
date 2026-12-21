# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluates modules/nixos.nix offline against a lightweight NixOS-surface stub and real `pkgs`,
# verifying package resolution, warning behavior, and recovery from stale nixpkgs attributes.
{
  pkgs,
  lib ? pkgs.lib,
}:
let
  clients = import ../lib/clients.nix { };
  groups = lib.attrNames clients;
  allSelections = lib.genAttrs groups (g: lib.attrNames clients.${g});

  stubNixos = {
    options = {
      environment.systemPackages = lib.mkOption {
        type = lib.types.listOf lib.types.package;
        default = [ ];
      };
      warnings = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
      };
    };
  };

  evalWith =
    testPkgs: selection:
    (lib.evalModules {
      modules = [
        stubNixos
        ../modules/nixos.nix
        {
          _module.args.pkgs = testPkgs;
          nixdb.clients = selection;
        }
      ];
    }).config;

  sortedDrvPaths = ps: lib.sort (a: b: a < b) (map (p: p.drvPath) ps);
  countWarnings = pred: ws: lib.length (lib.filter pred ws);

  empty = evalWith pkgs { };
  full = evalWith pkgs allSelections;
  quiet = evalWith pkgs {
    wire = [ "mariadb" ];
    file = [ "sqlite" ];
  };
  stalePkgs = pkgs // {
    pgcli = throw "pgcli was renamed";
  };
  stale = evalWith stalePkgs {
    wire = [
      "pgcli"
      "mariadb"
    ];
  };

  expectedFullPackages = [
    pkgs.postgresql
    pkgs.pgcli
    pkgs.mariadb.client
    pkgs.mongosh
    pkgs.usql
    pkgs.rainfrog
    pkgs.sqlite-interactive
    pkgs.sqlcipher
    pkgs.boltbrowser
  ];

  results = {
    "empty selection installs no packages" = empty.environment.systemPackages == [ ];

    "empty selection emits no warnings" = empty.warnings == [ ];

    "full selection installs 9 packaged clients" = lib.length full.environment.systemPackages == 9;

    "full selection resolves every expected derivation" =
      sortedDrvPaths full.environment.systemPackages == sortedDrvPaths expectedFullPackages;

    "full selection emits exactly 2 warnings" = lib.length full.warnings == 2;

    "full selection warns once that bbolt has no nixpkgs derivation" =
      countWarnings (w: lib.hasInfix "bbolt" w && lib.hasInfix "no nixpkgs derivation" w) full.warnings
      == 1;

    "full selection warns once that psql installs server binaries" =
      countWarnings (w: lib.hasInfix "psql" w && lib.hasInfix "SERVER binaries" w) full.warnings == 1;

    "full selection emits no stale-mapping warnings" =
      countWarnings (w: lib.hasInfix "no longer resolves" w) full.warnings == 0;

    "quiet subset installs 2 packages" = lib.length quiet.environment.systemPackages == 2;

    "quiet subset resolves mariadb.client and sqlite-interactive" =
      sortedDrvPaths quiet.environment.systemPackages == sortedDrvPaths [
        pkgs.mariadb.client
        pkgs.sqlite-interactive
      ];

    "quiet subset emits no warnings" = quiet.warnings == [ ];

    "stale attribute selection installs the 1 healthy package" =
      lib.length stale.environment.systemPackages == 1;

    "stale attribute selection resolves mariadb.client" =
      sortedDrvPaths stale.environment.systemPackages == sortedDrvPaths [ pkgs.mariadb.client ];

    "stale attribute selection emits exactly 1 warning" = lib.length stale.warnings == 1;

    "stale attribute warning names pgcli and stale resolution" =
      countWarnings (w: lib.hasInfix "pgcli" w && lib.hasInfix "no longer resolves" w) stale.warnings
      == 1;
  };

  failed = lib.attrNames (lib.filterAttrs (_: passed: !passed) results);
in
if failed == [ ] then
  pkgs.emptyFile
else
  throw ''
    nixdb: nixos-eval check failed. Failing assertions:
    ${lib.concatMapStringsSep "\n" (f: "  - ${f}") failed}
  ''
