# Reads the project modules from src/modules/. This file holds no module data
# of its own, so the Nix modules always match what lucidglyph.sh installs.
#
# Environment module format, one assignment per line:
#
#   KEY=value
#   KEY="value with spaces"
#
# Empty lines and lines starting with `#` are skipped. Each file must also be
# valid POSIX sh: the checks in nix/dev source the files with sh and compare
# the result with the values parsed here.
{ lib }:
let
  root = ../src/modules;

  ids =
    group:
    map (name: "${group}/${name}") (
      lib.attrNames (
        lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".conf" name) (
          builtins.readDir (root + "/${group}")
        )
      )
    );

  unquote =
    value:
    let
      quoted = q: lib.stringLength value >= 2 && lib.hasPrefix q value && lib.hasSuffix q value;
    in
    if quoted "\"" || quoted "'" then lib.substring 1 (lib.stringLength value - 2) value else value;

  parseLine =
    id: line:
    let
      match = builtins.match "([A-Za-z_][A-Za-z0-9_]*)=(.*)" line;
    in
    if match == null then
      throw "lucidglyph: ${id}: expected KEY=value, got: ${line}"
    else
      lib.nameValuePair (lib.elemAt match 0) (unquote (lib.elemAt match 1));

  parseEnvironment =
    id:
    map (parseLine id) (
      lib.filter (line: line != "" && !lib.hasPrefix "#" line) (
        map lib.trim (lib.splitString "\n" (builtins.readFile (root + "/${id}")))
      )
    );
in
{
  # Module IDs, in the same `group/file.conf` form as the script's --blacklist.
  modules = ids "environment" ++ ids "fontconfig";

  path = id: root + "/${id}";

  # Environment variables from every environment module not in `exclude`.
  environment =
    exclude:
    lib.listToAttrs (lib.concatMap parseEnvironment (lib.subtractLists exclude (ids "environment")));

  # Fontconfig module IDs not in `exclude`.
  fontconfig = exclude: lib.subtractLists exclude (ids "fontconfig");
}
