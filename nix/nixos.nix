# NixOS module: the system-wide install.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.fonts.lucidglyph;
  lucidglyph = import ./lib.nix { inherit lib; };
in
{
  _class = "nixos";

  imports = [ ./options.nix ];

  config = lib.mkIf cfg.enable {
    # Session variables go to the PAM environment as well as the shell init,
    # the same as the /etc/environment entries of the install script, so
    # graphical sessions get them too.
    environment.sessionVariables = lib.mapAttrs (_: lib.mkDefault) (lucidglyph.environment cfg.exclude);

    # NixOS builds /etc/fonts as one directory, so single files cannot be
    # added with environment.etc. confPackages is the way the fontconfig
    # module merges extra conf.d files. It is marked internal in nixpkgs.
    fonts.fontconfig.confPackages = [
      (pkgs.linkFarm "lucidglyph-fontconfig" (
        map (id: {
          name = "etc/fonts/conf.d/${baseNameOf id}";
          path = lucidglyph.path id;
        }) (lucidglyph.fontconfig cfg.exclude)
      ))
    ];
  };
}
