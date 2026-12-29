# Options shared by the NixOS and Home Manager modules.
{ lib, ... }:
let
  lucidglyph = import ./lib.nix { inherit lib; };
in
{
  options.fonts.lucidglyph = {
    enable = lib.mkEnableOption "the lucidglyph font rendering tweaks";

    exclude = lib.mkOption {
      type = lib.types.listOf (lib.types.enum lucidglyph.modules);
      default = [ ];
      example = [
        "environment/lucidglyph-qt-vf-no-synthesized-bold.conf"
        "fontconfig/11-lucidglyph-grayscale.conf"
      ];
      description = ''
        Modules to leave out. Uses the same module names as the
        `--blacklist` option of the install script, without glob patterns.
      '';
    };
  };
}
