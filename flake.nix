{
  description = "Improvements for the Linux font rendering stack";

  # No inputs: the modules use the pkgs of the configuration that imports them.
  # Checks live in nix/dev, so their inputs stay out of users' lock files.
  outputs = _: {
    nixosModules.default = ./nix/nixos.nix;
    homeModules.default = ./nix/home.nix;
  };
}
