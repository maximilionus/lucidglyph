# Builds a NixOS and a Home Manager configuration with the modules enabled,
# then checks that fontconfig applies the rules and that the environment
# values match the upstream files.
{
  pkgs,
  nixpkgs,
  home-manager,
}:
let
  inherit (pkgs) lib;
  lucidglyph = import ../lib.nix { inherit lib; };

  # Interpolated so the files are copied to the store and become build inputs.
  envFiles = map (id: "${lucidglyph.path id}") (
    lib.filter (lib.hasPrefix "environment/") lucidglyph.modules
  );
  envKeys = lib.attrNames (lucidglyph.environment [ ]);
  embolden = "fontconfig/20-lucidglyph-embolden.conf";

  nixos =
    extra:
    (nixpkgs.lib.nixosSystem {
      modules = [
        ../nixos.nix
        {
          nixpkgs.hostPlatform = pkgs.stdenv.hostPlatform.system;
          boot.isContainer = true;
          system.stateVersion = lib.trivial.release;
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

  # Runs fc-match on a small DejaVu Sans with only `confDir` loaded.
  # Results go to ./match.
  fcMatch = confDir: ''
    export HOME=$TMPDIR
    cat > fonts.conf <<EOF
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      <dir>${pkgs.dejavu_fonts}/share/fonts</dir>
      <cachedir>$TMPDIR/fc-cache</cachedir>
      <include>${confDir}</include>
    </fontconfig>
    EOF
    FONTCONFIG_FILE=$PWD/fonts.conf fc-match -v 'DejaVu Sans:pixelsize=10' > match
  '';

  # rgba 5 is FC_RGBA_NONE, set by 11-lucidglyph-grayscale.conf.
  # embolden is set below 14px by 20-lucidglyph-embolden.conf.
  expectMatch = ''
    expect() {
      grep -q "$1" match || { echo "fc-match: missing '$1'" >&2; cat match >&2; exit 1; }
    }
    reject() {
      if grep -q "$1" match; then echo "fc-match: unexpected '$1'" >&2; cat match >&2; exit 1; fi
    }
  '';

  # The environment modules are valid POSIX sh, so sourcing them with dash in
  # an empty environment gives the reference value of each variable. `get`
  # maps a variable name to a command that prints the value the
  # configuration delivers.
  expectEnv =
    name: get:
    lib.concatMapStrings (key: ''
      expected=$(env -i ${pkgs.dash}/bin/dash -c 'set -a; for f in ${toString envFiles}; do . "$f"; done; ${pkgs.coreutils}/bin/printenv ${key}')
      actual=$(${get key} || true)
      if [ -z "$expected" ] || [ "$expected" != "$actual" ]; then
        echo "${name}: ${key}: expected '$expected', got '$actual'" >&2
        exit 1
      fi
    '') envKeys;

  check =
    name: script:
    pkgs.runCommand "lucidglyph-${name}" { nativeBuildInputs = [ pkgs.fontconfig ]; } ''
      ${expectMatch}
      ${script}
      touch $out
    '';

  os = nixos { };
  osExclude = nixos { fonts.lucidglyph.exclude = [ embolden ]; };
  hm = home { };
  pamEnvironment = pkgs.writeText "pam-environment" os.environment.etc."pam/environment".text;

  printenv = "${pkgs.coreutils}/bin/printenv";
in
{
  nixos = check "nixos" ''
    ${fcMatch "${os.environment.etc.fonts.source}/conf.d"}
    expect 'rgba: 5'
    expect 'embolden: True'

    ${expectEnv "set-environment" (
      key: "(. ${os.system.build.setEnvironment} >/dev/null; ${printenv} ${key})"
    )}

    # pam_env format: KEY  DEFAULT="value"
    ${expectEnv "pam/environment" (
      key: "sed -n 's/^${key}[[:space:]]*DEFAULT=\"\\(.*\\)\"$/\\1/p' ${pamEnvironment}"
    )}
  '';

  nixos-exclude = check "nixos-exclude" ''
    confd=${osExclude.environment.etc.fonts.source}/conf.d
    if [ -e "$confd/${baseNameOf embolden}" ]; then
      echo "excluded module installed: ${embolden}" >&2
      exit 1
    fi
    ${fcMatch "$confd"}
    expect 'rgba: 5'
    reject 'embolden: True'
  '';

  home-manager = check "home-manager" ''
    ${fcMatch "${hm.home-files}/.config/fontconfig/conf.d"}
    expect 'rgba: 5'
    expect 'embolden: True'

    ${expectEnv "hm-session-vars.sh" (
      key: "(. ${hm.home.path}/etc/profile.d/hm-session-vars.sh; ${printenv} ${key})"
    )}

    # The generator prints shell-quoted KEY=value lines for systemd.
    ${expectEnv "environment.d" (
      key:
      "(set -a; eval \"$(XDG_CONFIG_HOME=${hm.home-files}/.config "
      + "${pkgs.systemd}/lib/systemd/user-environment-generators/30-systemd-environment-d-generator)\"; "
      + "${printenv} ${key})"
    )}
  '';
}
