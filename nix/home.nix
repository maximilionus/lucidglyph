# Home Manager module: the per-user install, for hosts that are not NixOS.
{
  config,
  lib,
  pkgs,
  osConfig ? null,
  ...
}:
let
  cfg = config.fonts.lucidglyph;
  lucidglyph = import ./lib.nix { inherit lib; };
  environment = lib.mapAttrs (_: lib.mkDefault) (lucidglyph.environment cfg.exclude);
in
{
  _class = "homeManager";

  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable {
    assertions = [
      (lib.hm.assertions.assertPlatform "fonts.lucidglyph" pkgs lib.platforms.linux)
    ];

    warnings = lib.optional (osConfig != null && (osConfig.fonts.lucidglyph.enable or false)) ''
      fonts.lucidglyph is enabled in both the NixOS and the Home Manager
      configuration. The NixOS module alone is enough.
    '';

    # Login shells read home.sessionVariables. Graphical sessions started by
    # systemd read ~/.config/environment.d.
    home.sessionVariables = environment;
    systemd.user.sessionVariables = environment;

    # Same file names and directory as the script's per-user install.
    # fonts.fontconfig.configFile is not used: it needs fonts.fontconfig.enable
    # and renames the files.
    xdg.configFile = lib.listToAttrs (
      map (id: lib.nameValuePair "fontconfig/conf.d/${baseNameOf id}" { source = lucidglyph.path id; }) (
        lucidglyph.fontconfig cfg.exclude
      )
    );
  };
}
