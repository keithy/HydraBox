# The HydraBox host, as a flake.
#
# nixos-anywhere installs this onto the box over ssh: it partitions the
# disk with disko, and then installs this configuration. So the flake
# is the whole host — the disk and the system together.
#
# The configuration is the *host's*, not the project's. It says what
# the host is — a Hydra CI server — and not what it builds. The
# project's own flake is what Hydra builds.

{
  description = "HydraBox — the Hydra CI host";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      disko,
      ...
    }:
    {
      nixosConfigurations.hydra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          # The disk, the box, and the Hydra services on it.
          ./disko.nix
          ./configuration.box.nix
          ./configuration.hydra.nix
        ];
      };

      # The host, as a package, for the boxes that want to build it.
      packages.x86_64-linux.hydra =
        self.nixosConfigurations.hydra.config.system.build.toplevel;
    };
}
