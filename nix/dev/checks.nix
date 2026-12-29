# Builds a NixOS and a Home Manager configuration with the modules enabled,
# then runs the shared tests from tests/ on what they produce. Only the setup
# and the Nix-specific outputs are handled here.
{
  pkgs,
  nixpkgs,
  home-manager,
}:
let
  inherit (pkgs) lib;

  # The repository, for the shared tests and the modules they read.
  root = ../..;

  embolden = "fontconfig/20-lucidglyph-embolden.conf";
  fonts = [
    pkgs.dejavu_fonts
    pkgs.font-awesome
  ];

  nixos =
    extra:
    (nixpkgs.lib.nixosSystem {
      modules = [
        ../nixos.nix
        {
          nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
          boot.isContainer = true;
          system.stateVersion = lib.trivial.release;
          fonts.packages = fonts;
          fonts.lucidglyph.enable = true;
        }
        extra
      ];
    }).config;

  home =
    extra:
    (home-manager.lib.homeManagerConfiguration {
      inherit pkgs;
      modules = [
        ../home.nix
        {
          home = {
            username = "test";
            homeDirectory = "/home/test";
            stateVersion = lib.trivial.release;
          };
          fonts.lucidglyph.enable = true;
        }
        extra
      ];
    }).config;

  check =
    name: script:
    pkgs.runCommand "lucidglyph-${name}" { nativeBuildInputs = [ pkgs.fontconfig ]; } ''
      export HOME=$TMPDIR XDG_CACHE_HOME=$TMPDIR/cache
      ${script}
      touch $out
    '';

  run = test: "bash ${root}/tests/${test}";

  os = nixos { };
  osExclude = nixos { fonts.lucidglyph.exclude = [ embolden ]; };
  hm = home { };

  pamEnvironment = pkgs.writeText "pam-environment" os.environment.etc."pam/environment".text;

  # The NixOS /etc/fonts/fonts.conf includes conf.d by absolute path. Point
  # it at the store path, since /etc does not exist in the build.
  nixosFontconfig = config: ''
    sed 's|/etc/fonts/|${config.environment.etc.fonts.source}/|g' \
      ${config.environment.etc.fonts.source}/fonts.conf > fonts.conf
    export FONTCONFIG_FILE=$PWD/fonts.conf
  '';

  # A distribution's fontconfig defaults, which read the user's
  # ~/.config/fontconfig/conf.d through 50-user.conf, as on a host that is
  # not NixOS.
  distroFontconfig = pkgs.writeText "fonts.conf" ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      ${lib.concatMapStrings (font: "<dir>${font}/share/fonts</dir>\n") fonts}
      <cachedir prefix="xdg">fontconfig</cachedir>
      <include>${pkgs.fontconfig.out}/etc/fonts/conf.d</include>
    </fontconfig>
  '';
in
{
  nixos = check "nixos" ''
    ${nixosFontconfig os}
    ${run "check-fontconfig.sh"}

    ${run "check-environment.sh"} ${os.system.build.setEnvironment}

    # pam_env format: KEY  DEFAULT="value". Rewritten to KEY="value" for sh.
    sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)[[:space:]]*DEFAULT=/\1=/p' ${pamEnvironment} > pam-environment
    ${run "check-environment.sh"} pam-environment
  '';

  nixos-exclude = check "nixos-exclude" ''
    if [ -e "${osExclude.environment.etc.fonts.source}/conf.d/${baseNameOf embolden}" ]; then
      echo "excluded module installed: ${embolden}" >&2
      exit 1
    fi
    ${nixosFontconfig osExclude}
    ${run "check-fontconfig.sh"} ${embolden}
  '';

  home-manager = check "home-manager" ''
    export FONTCONFIG_FILE=${distroFontconfig}
    export XDG_CONFIG_HOME=${hm.home-files}/.config
    ${run "check-fontconfig.sh"}

    ${run "check-environment.sh"} ${hm.home.path}/etc/profile.d/hm-session-vars.sh

    # The generator prints shell-quoted KEY=value lines.
    ${pkgs.systemd}/lib/systemd/user-environment-generators/30-systemd-environment-d-generator > environment.d
    ${run "check-environment.sh"} environment.d
  '';
}
