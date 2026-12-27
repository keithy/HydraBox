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
      # The host, with nothing on it.
      #
      # The disk and the box layer, and no services. It is the floor
      # the other outputs are built on — they are this, plus their
      # layer — and it is what a box with too little memory for the
      # services can still install, so it says whether the disk and
      # the system are the problem, or the services.
      #
      # The estate calls its own floor "base". This one is called
      # "box" because what it holds is the box — the disk and the
      # machine — and the layers above it add what the box does.
      #
      # It is called box because that is what it holds: the box
      # layer, which is what this host is as a machine. The estate
      # names its own layers the same way.
      nixosConfigurations.box = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          disko.nixosModules.disko
          ./disko.nix
          ./configuration.box.nix
        ];
      };

      # The host, with what every host of this kind has on it.
      #
      # The box, plus the base: the packages and the diagnostics a
      # build host wants. The box's module list is taken from the
      # box's own configuration, so the layers are built on one
      # another rather than listed side by side — and a change to the
      # box cannot be forgotten in the layers above.
      nixosConfigurations.base = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          self.nixosConfigurations.box.config.nixpkgs.modules
          ./configuration.base.nix
        ];
      };

      # The host: a Hydra CI server.
      #
      # The base, plus the Hydra services.
      nixosConfigurations.hydra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          self.nixosConfigurations.base.config.nixpkgs.modules
          ./configuration.hydra.nix
        ];
      };

      # The host, as a Kubernetes node as well.
      #
      # The same host, with the Kubernetes layer added. It is opt-in:
      # the box names the output it wants, in its meta, and this is
      # the one that has Kubernetes in it.
      nixosConfigurations.hydra-k8s = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          self.nixosConfigurations.base.config.nixpkgs.modules
          ./configuration.hydra.nix
          ./configuration.k8s.nix
        ];
      };

      # The host, published through a Cloudflare tunnel.
      #
      # The same host, with the cloudflared layer added. It is
      # opt-in: the box names the output it wants, in its meta, and
      # this is the one that publishes itself through a tunnel.
      nixosConfigurations.hydra-cloudflared = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          self.nixosConfigurations.base.config.nixpkgs.modules
          ./configuration.hydra.nix
          ./configuration.cloudflared.nix
        ];
      };

      # The hosts, as packages, for the boxes that want to build them.
      packages.x86_64-linux.box =
        self.nixosConfigurations.box.config.system.build.toplevel;
      packages.x86_64-linux.base =
        self.nixosConfigurations.base.config.system.build.toplevel;
      packages.x86_64-linux.hydra =
        self.nixosConfigurations.hydra.config.system.build.toplevel;
      packages.x86_64-linux.hydra-k8s =
        self.nixosConfigurations.hydra-k8s.config.system.build.toplevel;
      packages.x86_64-linux.hydra-cloudflared =
        self.nixosConfigurations.hydra-cloudflared.config.system.build.toplevel;
    };
}
